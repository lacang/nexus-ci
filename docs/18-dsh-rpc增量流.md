# 18 · DSH 官方 RPC 增量流（Nexus v0.3.1）

## 结论

Nexus 对 DSH 的对话流已从「轮询 `/m/api/history` 整段」升级为 **DSH 官方 RPC `session/follow` WebSocket 增量流**：

- 文本 delta 来自真实 `assistant-stream` 帧里的 `chunk.type == "text-delta"`；
- 工具/阶段/完成来自同一 `session/follow` 流里的持久 `event` 帧；
- 官方 RPC 握手、调用或流式失败时，自动保留现有 `/m/api` 轮询降级，并在日志、任务事件和 SSE 中明确标注 `fallback`，不伪造 delta。

协议依据是当前运行安装的 DSH `0.2.2-rc.5` 源码与文档，未做猜测：

- `/opt/data/.dsh_npm/lib/node_modules/@deepseek-ai/dsh/docs/api-gateway.md`
- `node_modules/@deepseek-ai/dsh-client-connection/src/{browser-auth,connect-protocol,rpc-host,rpc}.ts`
- `node_modules/@deepseek-ai/dsh-api-gateway/src/{stream-protocol,stream-server,index}.ts`
- `node_modules/@deepseek-ai/dsh-api-session-controller/src/{index,types,web/controller,assistant-stream}.ts`
- `node_modules/@deepseek-ai/dsh-llm/src/types.ts`（`StreamChunk`）

## 1. 官方 RPC 协议（实测确认）

### 1.1 握手与鉴权

运行中的 `dsh web`（`node .../dsh web --host 172.17.0.2 --port 3080 --no-open`）在启动日志打印 launch token。当前部署日志为 `/opt/data/cache/dsh-web.log`（`start_dsh.sh` 写入）。token 只由服务端读取，不写入 Nexus 前端、文档或日志。

```http
GET /connect?token=<launch-token>&interactions=none HTTP/1.1
Host: 127.0.0.1:3080
```

成功响应：

```http
HTTP/1.1 302 Found
Location: ./api/remote.mux
Set-Cookie: dsh-auth-<authority-hash>=<signed-cookie>; Path=/; HttpOnly; SameSite=Strict
```

- 该 Cookie 绑定当前 Host authority，后续 HTTP RPC 与 WebSocket 升级都用它鉴权；不接受 `Authorization` 头 token。
- `/connect` 会创建一个 API Peer；一个 Peer 只允许一个 WebSocket 连接，WebSocket 关闭后该 Peer 被清理，旧 Cookie 失效。因此 Nexus 每轮对话新建一次 API Peer/流。
- `interactions=none` 是 API 调用方默认值，不参与浏览器端转发事件，满足纯流式消费。

### 1.2 一元 RPC（发送消息）

```http
POST /api/session/prompt
Content-Type: application/json
Cookie: <API Cookie>
```

```json
{
  "type": "client-request",
  "rpcId": "<uuid>",
  "method": "session/prompt",
  "payload": {
    "args": {
      "request": {
        "requestId": "<uuid>",
        "sessionId": "<sid>",
        "mode": "queue",
        "content": [
          {"type": "text", "text": "..."},
          {"type": "image", "mediaType": "image/png", "data": "<base64>", "name": "..."}
        ]
      }
    }
  }
}
```

成功响应：

```json
{"type":"server-response","rpcId":"...","result":{"ok":true,"value":{"accepted":true}}}
```

失败响应为 `result.ok == false`，带 `error.code/message/details`（如 `gateway/arguments-invalid`、`session/not-found`）。请求体中的 `method` 必须与路径 `/api/<namespace>/<method>` 一致；参数名必须匹配生成契约（`session/prompt`、`session/create`、`session/follow` 的参数名都是 `request`）。

### 1.3 流式 RPC（`/api/remote.mux`）

连接：

```text
WS ws://127.0.0.1:3080/api/remote.mux
Cookie: <API Cookie>
```

打开一条 `session/follow` 逻辑流：

```json
{
  "type": "open",
  "streamId": "<uuid>",
  "endpoint": "session/follow",
  "payload": {
    "args": {
      "request": {
        "address": {"kind": "session", "sessionId": "<sid>"},
        "activate": true,
        "assistantStream": true,
        "maxMessages": 1
      }
    }
  }
}
```

Host 返回的 WebSocket 文本帧：

| 帧 | 格式 | 说明 |
|---|---|---|
| `item` | `{"type":"item","streamId":"...","value":...}` | 正常下行项 |
| `error` | `{"type":"error","streamId":"...","error":{"code","message","details"}}` | 业务/协议失败，终止该逻辑流 |
| `end` | `{"type":"end","streamId":"..."}` | 流结束 |

`session/follow` 的 `item.value` 有三类：

1. **opening snapshot**（第一条）
   ```json
   {"type":"snapshot","header":{...},"cursor":2,"records":[...],"hasMore":false,"projections":{...},"assistantStream":{...}}
   ```
   `cursor` 是打开时已覆盖的持久事件 seq。Nexus 先打开 follow 并等到 snapshot，再发 `session/prompt`，因此后续帧才是本轮增量；snapshot 里的历史 `records` 不重放，避免旧消息重复。
2. **持久事件**
   ```json
   {"type":"event","event":{"type":"turn/start","seq":4,"time":...,"data":{...}}}
   ```
   常见类型：`turn/start`、`user/message`、`assistant/message`、`tool/call`、`tool/result`、`todo/write`、`step/end`、`turn/end`。
3. **进程内增量帧**
   ```json
   {"type":"assistant-stream","frame":{"type":"chunk","attemptId":"...","revision":3,"index":7,"time":...,"chunk":{"type":"text-delta","index":0,"text":"杭"}}}
   ```
   `frame.type` 为 `start` / `chunk` / `end`。`frame.chunk` 是 DSH `StreamChunk`：
   `text-delta`、`reasoning-delta`、`tool-call-delta`、`block-start`、`block-end`、`usage`、`finish`。
   **Nexus 只把 `text-delta` 的 `text` 作为文本 `delta` 下发**；`reasoning-delta` 只发一次「DSH 思考中」状态，不暴露思考文本；其余 chunk 不伪造文本。

取消逻辑流：`{"type":"cancel","streamId":"..."}`（Nexus 在 turn 完成或异常关闭时发送，随后关闭 WebSocket）。

### 1.4 本轮完成判定

以 `session/follow` 中 `event.type == "turn/end"` 为完成信号；`data.reason.kind` 可为 `completed` / `cancelled` 等。`assistant-stream` 的 `end` 只表示生成结束，不能替代 `turn/end`。

## 2. 实现位置

### 2.1 新增适配器：`prototype/adapters/dsh_rpc.py`

| 符号 | 作用 |
|---|---|
| `discover_launch_token()` | 从 `dsh web` 日志读取最近一次 launch token；错误消息不回显 token |
| `prompt_content()` | 把 Nexus text/images 转成官方 `session/prompt` 的 content parts |
| `translate_follow_frame()` | 把真实 follow 帧归一为 `delta` / `tool` / `status` / `assistant_message` / `turn_end`；纯函数，可单测 |
| `snapshot_cursor()` | 识别 opening snapshot 的 cursor |
| `DshRpcClient` | `/connect` 换 Cookie、一元 RPC、`/api/remote.mux` 连接与关闭 |
| `DshFollow` | 打开 `session/follow`、等待 snapshot、发 `session/prompt`、读后续帧 |

### 2.2 修改 `prototype/server.py`（只改 DSH 流式/辅助部分）

- 配置（约 51–52 行）：
  - `DSH_RPC_ENABLED`：`NEXUS_DSH_RPC=0/false/off/no` 可关闭官方 RPC；
  - `DSH_RPC_LAUNCH_LOG`：默认 `/opt/data/cache/dsh-web.log`，可用 `NEXUS_DSH_RPC_LAUNCH_LOG` 覆盖；
  - `DSH_RPC_LOG = logging.getLogger("nexus.dsh_rpc")`。
- `_dsh_rpc_reason()` / `_dsh_rpc_fallback_notice()`（约 1889–1904 行）：降级时写 `WARNING` 日志，并写任务事件 `task.notice`：
  `{"kind":"rpc_fallback","stage":"connect|prompt|stream|import","reason":"...","transport":"mobile_api_poll","source":"dsh_rpc"}`。
- `_dsh_stream_poll()`（约 1906 行）：保留原 `/m/api/history` 轮询逻辑，参数化支持「RPC 已接单后断流」的续轮询（`send=False`、从最后已见 seq 继续、不重复发消息/不重复 delta）。
- `_dsh_stream()`（约 1996 行）：
  1. 新建 `DshRpcClient` → `/connect` → `DshFollow.open(sid)` 等到 snapshot；
  2. `session/prompt` 发送消息；
  3. 消费 follow 帧：`text-delta` 转 `delta`，工具转 `tool`，阶段转 `status`，`turn/end` 后发 `done`；
  4. 任何阶段失败按阶段降级：
     - 连接/打开 follow 失败 → 降级 `/m/api/send` + 轮询；
     - prompt 失败（未接单）→ 降级 `/m/api/send` + 轮询；
     - prompt 已接单后断流/异常 → 不重发，按最后 seq 轮询 `/m/api/history` 续接。
- 未改动鉴权、安全策略、其他端点；`api_send`、`api_stop` 保持原样。停止仍走 `/m/api/sessions/stop`，DSH 取消后 `session/follow` 会收到 `turn/end`。

### 2.3 降级标记

官方 RPC 不可用或中断时：

- 服务端日志：`nexus.dsh_rpc` WARNING，包含 stage/sid/reason；
- 任务事件：`task.notice`，`kind=rpc_fallback`；
- SSE：先发 `{"type":"status","stage":"DSH 增量流不可用，降级轮询","source":"fallback"}`（或中断/发送失败对应文案）；
- 轮询 `meta`：`transport: "mobile_api_poll"`，带 `fallback: true` 与 `fallback_reason`；
- 轮询 `delta` 标注 `source: "mobile_api_poll.event.assistant_message"`，与 RPC delta 的 `source: "dsh_rpc.assistant_stream.text_delta"` 可区分。

## 3. 实测证据

证据文件：`results/dsh_rpc_v031.txt`（2026-12-24 02:51:34 +0800 生成，token 不落盘）。

### 3.1 直接调用线上 DSH 官方 RPC

- 会话：`session-89cea85d-10c3-42d6-bc99-86c7c662a9af`
- 鉴权：`GET http://127.0.0.1:3080/connect?token=<redacted>&interactions=none` → 302 + API Cookie
- 发送：`POST http://127.0.0.1:3080/api/session/prompt`
- 流：`WS ws://127.0.0.1:3080/api/remote.mux`，`endpoint=session/follow`，`follow_cursor_at_open=2`
- 耗时：总 `4.218s`，首个 delta `4.096s`
- delta 数量：**10**（均为 `assistant-stream/chunk/text-delta`）
- 文本：`杭州：西湖烟雨映千年宋韵，数字经济活力之都。`
- 帧序列（节选）：`event:turn/start@4` → `assistant-stream:start` → `assistant-stream:chunk:block-start` → 10×`assistant-stream:chunk:text-delta` → `assistant-stream:chunk:block-end/usage/finish` → `event:assistant/message@17` → `assistant-stream:end` → `event:step/end@18` → `event:turn/end@19`；`turn_end=True`。

### 3.2 经 Nexus 临时端口副本（3096，不改生产 3095）

- 会话：`e0137a5b-a12e-4ff8-90a0-5d799ae79b87`
- URL：`POST http://127.0.0.1:3096/api/agents/dsh/sessions/e0137a5b-a12e-4ff8-90a0-5d799ae79b87/message`
- 耗时：总 `5.496s`，首个 delta `5.440s`
- delta 数量：**7**，文本：`杭州是西湖畔千年古城，半城山水半城诗。`
- SSE 序列：`status:DSH 已接单:dsh_rpc` → `meta:dsh_rpc:queue` → `status:DSH 正在执行:dsh_rpc.turn_start` → `status:DSH 正在生成:dsh_rpc.assistant_stream` → `status:DSH 思考中:...reasoning_delta` → 7×`delta:dsh_rpc.assistant_stream.text_delta` → `status:DSH 回复已生成:...assistant_stream` → `done`。

### 3.3 降级实测（3097，故意让 launch log 缺失）

- 会话：`8f10f210-414a-4fc6-a809-afc687f55aa6`
- 结果：SSE 先出现 `status: DSH 增量流不可用，降级轮询`（`source=fallback`），随后 `DSH 已接单` / `DSH 正在执行`（`source=mobile_api_poll`），最终 `delta` 文本 `收到`，`elapsed≈5.01s`。
- 任务事件库 `/tmp/nexus-rpc-3097/events.db` 查到 `task.notice`：
  `{"kind":"rpc_fallback","stage":"connect","reason":"DshRpcError: launch log unreadable: /nonexistent/dsh-web.log (FileNotFoundError)","transport":"mobile_api_poll","source":"dsh_rpc"}`。
- 轮询 `meta` 带 `transport=mobile_api_poll, fallback=true`。

### 3.4 单元测试

```bash
cd /opt/data/nexus
/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_dsh_rpc.py -v
```

2026-12-24 实测：默认运行 14 项中 13 项通过、1 项 live 用例跳过；设置 `NEXUS_DSH_RPC_LIVE=1` 后 14/14 全部通过（live 用例真实会话 `session-a6ef3390-c22f-4c87-9557-81b18928b180`，`elapsed=3.81s`，`deltas=1`，文本 `收到`）。

## 4. 可复现命令

### 4.1 单测（不发模型消息）

```bash
cd /opt/data/nexus
/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_dsh_rpc.py -v
```

### 4.2 实时单测（真实创建短会话并发送短消息）

```bash
cd /opt/data/nexus
NEXUS_DSH_RPC_LIVE=1 /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_dsh_rpc.py -v
```

### 4.3 直接联调 + 临时 Nexus 3096 副本（生成证据文件）

```bash
# 临时副本（独立 state，不影响 3095）
cd /opt/data/nexus/prototype
rm -rf /tmp/nexus-rpc-3096 && mkdir -p /tmp/nexus-rpc-3096
NEXUS_STATE_DIR=/tmp/nexus-rpc-3096 NEXUS_PASS_FILE=/opt/data/.nexus_pass \
  /opt/hermes/.venv/bin/python -m uvicorn server:app --host 127.0.0.1 --port 3096 --log-level warning

# 另一个终端/后台执行：
cd /opt/data/nexus
/opt/hermes/.venv/bin/python scripts/verify_dsh_rpc.py \
  --prompt "请用一句20字左右的话介绍杭州。" \
  --out results/dsh_rpc_v031.txt \
  --nexus-base http://127.0.0.1:3096
```

脚本只读 launch token，不打印 token/口令；输出包含 URL、帧序列、delta 数量、首 delta 与总耗时。

### 4.4 降级复现

```bash
cd /opt/data/nexus/prototype
rm -rf /tmp/nexus-rpc-3097 && mkdir -p /tmp/nexus-rpc-3097
NEXUS_STATE_DIR=/tmp/nexus-rpc-3097 NEXUS_PASS_FILE=/opt/data/.nexus_pass \
  NEXUS_DSH_RPC_LAUNCH_LOG=/nonexistent/dsh-web.log \
  /opt/hermes/.venv/bin/python -m uvicorn server:app --host 127.0.0.1 --port 3097 --log-level warning
# 再用 Nexus 登录后 POST /api/agents/dsh/sessions/{sid}/message，或复用 4.3 的脚本逻辑
```

## 5. 限制与注意事项

1. **launch token 来源**：当前从 `/opt/data/cache/dsh-web.log` 读取（由 `start_dsh.sh` 写入）。若 DSH 换启动方式、日志被轮转/删除或 token 行缺失，官方 RPC 会握手失败并自动降级轮询；可用 `NEXUS_DSH_RPC_LAUNCH_LOG` 指向实际日志。token 不是长期凭据，DSH 重启后需日志中有新 token。
2. **每轮一条 API Peer/WebSocket**：官方 `/connect` 产生的 Peer 与 WebSocket 生命周期绑定；当前实现未做 WebSocket 断线重连/`session/follow` 续订。流断在 prompt 已接单后会降级到 `/m/api/history` 从最后已见 seq 续轮询，不重发消息；如果断在流式文本中途，已下发的 delta 保留，轮询只补后续持久消息（不会重复整段）。
3. **快照不重放**：`session/follow` 打开时会返回历史 snapshot，Nexus 只取 cursor 并忽略 records，以避免旧消息重复。实现顺序是「先开 follow 等 snapshot，再发 prompt」；如果先发 prompt 再开 follow，本轮已产生的 assistant-stream baseline 可能被跳过（当前路径不会这样用）。
4. **delta 粒度由上游决定**：短中文回复可能只有 1 个 `text-delta`（如「收到」），长回复实测 7–12 个；每个 delta 都来自真实 `assistant-stream/chunk/text-delta`，不是按字符切分伪造。
5. **reasoning 不暴露**：`reasoning-delta` 只映射为一次「DSH 思考中」状态（服务端对重复状态做了去重），不把思考文本下发为 `delta`。
6. **图片**：官方 `session/prompt` 的 image part 形状已按生成契约实现并单测；本次实测只发文本，未做真实图片端到端测试。图片失败时仍会走降级 `/m/api/send`。
7. **停止**：`api_stop` 未改动，仍调用 `/m/api/sessions/stop`；本轮 `session/follow` 会收到 `turn/end`。若要纯官方 RPC 停止可后续改用 `session/cancel`，本轮未改。
8. **生效需要重启 3095**：生产进程 3095 在改动前已加载旧 `server.py`（PID 133002），本次未重启/未杀。代码与临时端口 3096/3097 实测已通过；**要让 3095 生效必须重启 Nexus 服务**（不影响 DSH，不要重启 DSH）。临时 3096/3097 已停止，生产 3095 仍在运行。
