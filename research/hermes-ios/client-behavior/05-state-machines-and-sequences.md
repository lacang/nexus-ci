# 05 · 客户端状态机、序列图与关键帧

- 所有图基于 pin `50deabc` 的 shared/desktop 行为抽象；**iOS 端没有源码**，所以“mobile”一栏是 M3 应实现的目标，不是现状。
- JSON 帧为**合成示意**（值/ID 为占位），字段名来自 `apps/shared/src/gateway-contract.generated.ts` 与客户端代码；不要当抓包原文。

## 1. 状态机

### 1.1 连接状态（transport + readiness）

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> connecting: connect(wsUrl)
    connecting --> transport_open: WebSocket open
    transport_open --> ready: 首个 gateway.ready + 握手完成<br/>(native 或 DialReadiness)
    transport_open --> error: open 前 error/close<br/>或 15s connect timeout
    ready --> closed: socket close / invalidate
    ready --> probing: visibility/focus/online/<br/>power-resume
    probing --> ready: probe 成功 / 仍有工作且延迟
    probing --> closed: probe 判死或 force close
    closed --> connecting: owner 退避重拨<br/>(300ms..15s 全抖动)
    error --> connecting: 手动重试/退避
    ready --> reauth: 401/403/ReauthRequired
    reauth --> connecting: 用户重新登录
    ready --> closed: 心跳 45s deadline<br/>或 stall probe 连败
    note right of ready
      Desktop 对 public dial 把 transport_open
      的 open 先映射为 connecting，直到 ready
    end note
```

- 共享层状态只有 `idle/connecting/open/closed/error`（`json-rpc-gateway.ts:19`）；`open` 发生在 transport open，不等于协议 ready。Desktop 用 `DialReadiness` 把 `open` 按到首个 `gateway.ready` 之后再放给订阅者，并把未 ready 的 `connectionState` 报为 `connecting`（`dial-readiness.ts:61-108`、`:125-165`；`client.ts:603-608`）。
- `native_dial` 是“canonical by provenance”，public dial 要等 ready 决定 wire；`gateway.ready.session_authority` 也会决定 canonical（`client.ts:640-645`、`:1320-1326`）。
- 心跳只在 ready 后、且 `gateway.ready.heartbeat=true` 才启动（`json-rpc-gateway.ts:710-712`）。
- 重连/退避由 owner 层（Desktop boot/secondary）驱动，不是共享 client 自动重连（`use-gateway-boot.ts:706-760`；`store/gateway.ts:700-713`）。

### 1.2 Session attach（`session.activate` / `session.resume`）

```mermaid
stateDiagram-v2
    [*] --> unbound
    unbound --> attaching: session.resume<br/>(或 session.activate)
    attaching --> held: replay barrier 未完成
    held --> attaching: replay 完成
    attaching --> bound: snapshot/messages/inflight/queued<br/>+ open_requests 已投递
    bound --> reattaching: 重连/切回/事件 replay_gap
    reattaching --> held: 新一轮 replay
    held --> bound: 合并完成
    bound --> unbound: 切会话/关闭
    note right of bound
      messages 是持久化权威；
      inflight/queued 是未落库 tail；
      open_requests 必须在 caller 看到结果前
      交给审批/追问 handler
    end note
```

- `session.activate` 用于暖缓存重绑；`session.resume` 用于冷启动/权威重读；canonical 把 `activate` 映射成 `resume` wire（`use-session-actions/index.ts:1300-1559`；`canonical-protocol.ts:386-388`）。
- `sessionReplayBarrier(sessionId)` 让历史读等待该 session 的 replay + held live 帧；socket 未开时返回 `false`（`json-rpc-gateway.ts:789-803`）。
- `session.replay_gap` → `session.resume({authoritativeSnapshot:true})`（`lifecycle.ts:338-383`）。

### 1.3 Turn / queue / stop

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> submitting: Enter / prompt.submit
    submitting --> admitted: receipt status started<br/>或 message.start
    submitting --> failed: pre-admission refusal<br/>(可重试同 submission_id)
    admitted --> streaming: message.start/delta
    streaming --> tool_running: tool.start
    tool_running --> streaming: tool.complete
    streaming --> waiting_input: approval.request/clarify.request
    tool_running --> waiting_input: approval.request/clarify.request
    waiting_input --> streaming: 回答/取消/超时
    streaming --> done: message.complete status=complete
    streaming --> interrupted: Stop / session.interrupt
    streaming --> failed: error / completion failure
    tool_running --> done: message.complete
    submitting --> queued: busy + queued:true
    queued --> admitted: 下一轮 FIFO
    queued --> cancelled: prompt.cancel
    streaming --> steer_queued: session.steer/redirect<br/>返回 queued
    steer_queued --> streaming: 插入下一工具边界/下一轮
    done --> idle
    interrupted --> idle
    failed --> idle
```

- Stop 只停当前 turn；后台进程/子 agent 继续（`stop-turn.ts:14-23`）。Stop 可带 `hold_queue:true` 暂停队列（`stop-turn.ts:162-191`），`prompt.resume_queue` 释放（`discard-lost-prompt.ts:22-46`）。
- `session.steer`/`redirect` 返回 `redirected`/`queued`（`use-prompt-actions/index.ts:1030-1074`）；`session.steer` 还分 visible correction 与 hidden prompt（`:1118-1165`）。
- `message.complete`/`error` 会清 prompt/todo/compacting（`message-stream.ts:599-615`；`status.ts:451-460`），所以状态必须从“等待输入/工具运行”回到终态。

### 1.4 审批 / 追问

```mermaid
stateDiagram-v2
    [*] --> parked: approval.request / server request<br/>或 clarify.request
    parked --> notified: native notification<br/>(非 replayed)
    parked --> answered: 用户选择/输入
    parked --> settled_other: 另一端回答<br/>approval.settled/clarify.settled
    parked --> timeout: request.cancel reason=timeout
    parked --> cancelled: Stop/turn end/清理
    answered --> settled: 响应/approval.respond<br/>/最后 clarify.lock
    settled --> [*]
    settled_other --> [*]
    timeout --> [*]
    cancelled --> [*]
    note right of parked
      canonical 需校验 prompt_id +
      execution_generation；stale 抛错；
      legacy 走 server request id；
      clarify 多题按 clarify.lock 串行
    end note
```

- 审批默认等 300s；桌面客户端 `approval.respond` 330s 且失败重试一次（`store/prompts.ts:670-745`）。clarify 无 300s 短超时（通道注释 3600s），靠 `request.cancel`/settled（`json-rpc-channel.ts:151`、`:646`）。
- canonical `approval.settled`/`clarify.settled` 任一 viewer 回答后清其他端（`input-requests.ts:66-105`）；legacy 通过 request id 响应，跨窗口走 RPC fallback（`prompts.ts:662-745`）。
- 桌面 native notification action 见 `approval-request.ts:73-93`、`native-notifications.ts:538-580`；iOS 是否实现待确认。

### 1.5 通知/错误

```mermaid
stateDiagram-v2
    [*] --> received: notification.show / error
    received --> shown: 去重(id/key/kind+session)
    shown --> cleared: notification.clear / 用户关闭 / TTL
    shown --> native: 后台且符合 kind 规则
    cleared --> [*]
    native --> [*]
    error --> cleared: 清 prompts/todo/compacting
```

- Desktop native kinds / `shouldFire` 规则：`native-notifications.ts:26-46`、`:192-220`；错误 surface：`lib/error-surface.ts:9-75`、`status.ts:427-495`。
- 这是 Desktop 规则；移动端 APNs/E2E/锁屏规则见 M1 `04`/`02`，不要直接套用 Desktop 的 `desktop` 通知偏好。

## 2. 序列图

### 2.1 握手：fold 与 `-32601` 回退

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway
    C->>G: WSS /api/ws (ticket/token; native_dial -> subprotocol)
    G-->>C: event gateway.ready {resumed_handshake, heartbeat, replay_epoch, session_authority, reply_surface}
    alt resumed_handshake = true
        C->>G: client.hello {capabilities, watermarks, replay_epoch, session_epochs}
        alt hello OK
            G-->>C: {capabilities_result, per_session_replay, open_requests}
            Note over C: adopt capabilities; replay per session; deliver open_requests before caller sees result
        else -32601 or timeout
            G-->>C: error -32601 / timeout
            Note over C: SAME socket; no redial
            C->>G: client.capabilities {server_requests: true}
            G-->>C: capabilities_result
            C->>G: session.events.since (each held session)
            G-->>C: replay windows + open_requests
        end
    else legacy
        C->>G: client.capabilities {server_requests: true}
        G-->>C: capabilities_result
        C->>G: session.events.since (each watermark)
        G-->>C: replay windows + open_requests
    end
    C->>G: client.capabilities {client: {name, version, kind: "mobile"}}
    G-->>C: capabilities_result (dedupe / decline flags)
```

- 首帧发送顺序：`client.capabilities {server_requests:true}` 或 `client.hello`；`client.kind` 身份是单独调用，可能在握手前后发（`json-rpc-channel.ts:795-829`、`:925-938`）。Desktop-local 会在 attach 时先发 `client.capabilities {desktop_local:true}`（`:444-449`）。
- `open_requests` 在 `client.hello`/`session.events.since` 结果返回前由 channel 重投（`json-rpc-channel.ts:669-682`、`:722-729`）。
- `gateway.ready.heartbeat` 为真才启动心跳（`json-rpc-gateway.ts:710-712`）。

### 2.2 重连、水位与重放

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway
    participant S as Session UI
    Note over C: socket closes; owner schedules backoff (300ms..15s jitter)
    C->>G: reconnect with fresh ticket (wsUrl re-minted)
    G-->>C: gateway.ready {heartbeat, replay_epoch, ...}
    Note over C: arm replayHold for sessions with lastSeenSeq
    C->>G: client.hello (watermarks) OR session.events.since per session
    G-->>C: per-session replay windows / open_requests
    Note over C: park live frames for held sessions
    C->>S: apply replay windows (seq-gated, replayed=true)
    C->>S: flush held live frames after replay
    C->>G: session.resume / session.activate
    G-->>C: snapshot {messages, inflight, queued, open_requests, pending_approval}
    Note over C: open_requests delivered before resolve; merge inflight/queued; reconcile REST
    C->>S: render final transcript
```

- 若 `snapshot_required` 返回：客户端清 cursor、发 `session.replay_gap`、consumer 发起权威 resume（`json-rpc-gateway.ts:1115-1129`；`lifecycle.ts:338-383`）。
- 若 `truncated`：跳过整个窗口、把 cursor 推到 head，历史读用 REST 重同步（`json-rpc-gateway.ts:1035-1046`、`:1147-1157`）。
- 若 backend 进程 epoch 变化：清非会话级 cursor；保留/重发已收到 live 帧（`:1183-1220`）。

### 2.3 发送 + 流式 + 完成

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway
    C->>G: prompt.submit {session_id, submission_id, text, attachments?}
    Note over C: optimistic user row id=user-<submission_id>
    G-->>C: receipt {submission_id, admission_id, user_row_id, status}
    G-->>C: event message.start {turn_id, user_submission_id}
    G-->>C: event message.delta {turn_id, segment, offset, text}
    G-->>C: event tool.start {tool_id, name, args}
    G-->>C: event tool.progress {tool_id, message, percent}
    G-->>C: event tool.complete {tool_id, name, result}
    G-->>C: event message.interim {turn_id, segment, text}
    G-->>C: event message.delta {turn_id, segment, offset, text}
    G-->>C: event message.complete {turn_id, status, text, persisted_turn}
    Note over C: bind user_row_id; delete journal; finalize; clear prompts/todo
```

- `prompt.submit` ack 与 `message.start` 可能乱序到达；`submission_id` 用于关联；若 `message.start` 先到，`appendPeerUserPrompt`/`markQueuedPromptStarted` 处理 peer/queued 行（`message-stream.ts:267-311`、`:381-405`）。
- `message.delta` 可能重发/乱序：按 `turn_id/segment/offset` 做 cursor（`segment-identity.ts:47-66`）；`tool.start/complete` 前 flush delta（`use-message-stream/index.ts:786-796`）。
- `message.complete` 后 `completeAssistantMessage` 处理 final/失败/interim 折叠、持久化 row id、usage（`index.ts:991-1170`）。

### 2.4 审批与追问（多端）

```mermaid
sequenceDiagram
    participant A as Client A
    participant B as Client B
    participant G as Gateway
    G-->>A: event approval.request {prompt_id, execution_generation, kind, choices}
    G-->>B: event approval.request {same prompt_id, ...}
    Note over A,B: deliveredPrompts dedupe by prompt_id; stale generation check
    A->>G: approval.respond {session_id, execution_generation, prompt_id, choice}
    G-->>B: event approval.settled {prompt_id}
    Note over B: clear card; do not answer again
    opt legacy server request
        G->>A: request id=7 method=approval {command, choices}
        A->>G: result id=7 {choice}
    end
    G-->>A: event clarify.request {prompt_id, questions/...}
    A->>G: clarify.lock {request_id, question_id, answer} (sequential)
    G-->>A: clarify.settled {prompt_id} (or tool.complete)
```

- canonical `approval.request`/`clarify.request` 由 Desktop 包装成 `ServerRequest` 交给同一 handler 注册表（`client.ts:71-79`、`:218-299`）；legacy 是真正的 server→client request（`channel.ts:590-667`）。
- `clarify` 多题按 `clarify.lock` 串行；最后一个 lock 结束整批（`clarify.ts:304-335`）。`clarify.respond` 用于 canonical prompt 的整单回答/`clarify.lock` 重定向（`client.ts:1109-1145`）。
- 超时：`request.cancel reason=timeout` → 清卡、system 行、toast（`input-requests.ts:244-270`）；审批 300s/客户端 330s（`prompts.ts:670-679`）。

### 2.5 Stop + 队列 hold / 恢复

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway
    C->>G: session.interrupt {session_id, hold_queue: true, execution_generation}
    Note over C: optimistic stopped state; busy=false, interrupted=true
    G-->>C: event message.complete {status: "interrupted", paused: true?}
    G-->>C: (background.complete / subagent.complete may still arrive)
    Note over C: Clear todos/prompts/clarify, but keep background processes/subagents
    opt user resumes queue
        C->>G: prompt.resume_queue {session_id}
        G-->>C: queue held=false (pending fanout)
    end
    alt Stop refused
        G-->>C: error (transient)
        Note over C: revert stopped state; Retry bound to same turn
    end
```

- 只有显式 `/stop`、rewind、session close/reset 才结束 background/subagent（`stop-turn.ts:17-19`）；Stop 失败只对同一 turn 给 Retry（`stop-turn.ts:81-147`）。
- 队列显示 paused；`prompt.resume_queue` 释放 hold（`discard-lost-prompt.ts:22-46`；`composer-queue.ts:855-890`）。

### 2.6 replay gap → 权威 resume

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway
    G-->>C: session.events.since result {snapshot_required: true, latest_seq}
    Note over C: delete cursor + session epoch
    C-->>C: dispatch session.replay_gap
    C->>G: session.resume {session_id, source: "desktop", ...}
    G-->>C: authoritative snapshot {messages, inflight, open_requests, ...}
    Note over C: replace/merge transcript; re-park pending prompts
```

- 触发条件：epoch 变化、ring 截断、cursor 过期/超前、cursor 淘汰（`json-rpc-gateway.ts:757-774`、`:1107-1129`）。
- 消费者只对 active session/tile 的匹配 owner 重 resume（`lifecycle.ts:338-383`）。

## 3. 关键帧示例（合成）

### 3.1 `gateway.ready`

```json
{
  "jsonrpc": "2.0",
  "method": "event",
  "params": {
    "type": "gateway.ready",
    "payload": {
      "skin": {},
      "change_events": true,
      "replay_epoch": "proc-7",
      "heartbeat": true,
      "session_authority": true,
      "reply_surface": true,
      "resumed_handshake": true
    }
  }
}
```

### 3.2 `client.hello`（首帧）

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "client.hello",
  "params": {
    "capabilities": {
      "server_requests": true,
      "client": {"name": "hermes-mobile", "version": "1.0", "kind": "mobile"}
    },
    "watermarks": {"s1": 42},
    "replay_epoch": "proc-7",
    "session_epochs": {"s1": "sess-e1"}
  }
}
```

返回示意：

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "result": {
    "capabilities_result": {
      "server_requests": ["approval", "clarify"],
      "declines_not_shown": true,
      "canonical_clarify_batch": true
    },
    "per_session_replay": [
      {
        "session_id": "s1",
        "events": [],
        "latest_seq": 45,
        "last_sequence": 45,
        "epoch": "sess-e1",
        "replay_epoch": "sess-e1",
        "truncated": false,
        "snapshot_required": false,
        "count": 0
      }
    ],
    "open_requests": []
  }
}
```

### 3.3 legacy `client.capabilities` 与 `session.events.since`

```json
{"jsonrpc":"2.0","id":2,"method":"client.capabilities","params":{"server_requests":true}}
```

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "method": "session.events.since",
  "params": {"session_id": "s1", "last_seen": 42, "replay_epoch": "sess-e1"}
}
```

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "result": {
    "events": [
      {"type": "message.delta", "session_id": "s1", "seq": 43, "replay_epoch": "sess-e1", "payload": {"turn_id": "t1", "segment": 0, "offset": 0, "text": "..."}}
    ],
    "latest_seq": 43,
    "truncated": false,
    "count": 1,
    "epoch": "sess-e1",
    "open_requests": []
  }
}
```

### 3.4 流式 delta 与工具

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"message.start","session_id":"s1","seq":44,"payload":{"turn_id":"t1","user_submission_id":"sub-1"}}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"s1","seq":45,"payload":{"turn_id":"t1","segment":0,"offset":0,"text":"正在读取…"}}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"tool.start","session_id":"s1","seq":46,"payload":{"tool_id":"call-1","name":"read_file","args":{"path":"/tmp/x"}}}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"tool.complete","session_id":"s1","seq":47,"payload":{"tool_id":"call-1","name":"read_file","result":"...","error":null}}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"message.complete","session_id":"s1","seq":48,"payload":{"turn_id":"t1","status":"complete","text":"…"}}}
```

> 真实 payload 还可能有 `timestamp`、`persisted_turn`、`response_previewed`、`error_surface`、`usage` 等；M3 应按 contract 完整解析，未知字段忽略。

### 3.5 审批/追问

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"approval.request","session_id":"s1","seq":49,"payload":{"prompt_id":"p1","execution_generation":3,"approval_kind":"command","command":"...","choices":["once","session","always","deny"]}}}
```

```json
{"jsonrpc":"2.0","id":10,"method":"approval.respond","params":{"session_id":"s1","profile":"default","execution_generation":3,"prompt_id":"p1","choice":"once"}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"approval.settled","session_id":"s1","payload":{"prompt_id":"p1"}}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"clarify.request","session_id":"s1","seq":50,"payload":{"prompt_id":"p2","execution_generation":3,"questions":[{"qid":"q1","question":"选哪个？","choices":["A","B"],"multi_select":false}]}}}
```

```json
{"jsonrpc":"2.0","id":11,"method":"clarify.lock","params":{"session_id":"s1","request_id":"p2","question_id":"q1","answer":"A"}}
```

> legacy 版本是服务端发 `{"id":7,"method":"approval","params":{...}}`，客户端回 `{"id":7,"result":{"choice":"once"}}`；两者不要混用。

### 3.6 Stop 与通知

```json
{"jsonrpc":"2.0","id":12,"method":"session.interrupt","params":{"session_id":"s1","hold_queue":true,"execution_generation":3}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"notification.show","payload":{"key":"credits.depleted","text":"…"}}}
```

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"notification.clear","payload":{"key":"credits.depleted","scope":"session"}}}
```

## 4. 时序常量速查

| 常量 | 值 | 位置 |
|---|---|---|
| 心跳间隔 / deadline | 15s / 45s | `json-rpc-channel.ts:243-255` |
| 最大 outstanding ping | 8 | `:251` |
| liveness probe 预算 | 5s | `gateway-liveness-policy.ts:44-46` |
| 有工作失败容忍 | 2 次 | `:62-63` |
| 延迟重探 | 3s | `:65-66` |
| connect open 超时 | 15s | `json-rpc-gateway.ts:87-90` |
| client.hello / replay 超时 | 10s | `:84-86` |
| 默认 RPC 超时 | 120s（Desktop 30s） | `json-rpc-channel.ts:243`；`client.ts:58` |
| prompt.submit ack | 1800s | `client.ts:59-67` |
| approval.respond | 330s（后端默认 300s） | `prompts.ts:670-679` |
| 重连 base/cap | 300ms / 15s | `reconnect-backoff.ts:27-40` |
| 稳定 open 重置 | 5s | `:33-38` |
| forced wake 合并 | 15s | `use-gateway-boot.ts:177` |
| 重连失败升级 toast | 300s | `:163` |
| ticket TTL | 30s，单次 | `web/src/lib/api.ts:290-317` |
| clarify 后端阻塞上限（注释） | 3600s | `json-rpc-channel.ts:151`、`:646` |
