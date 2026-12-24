# 01 · 连接生命周期（握手、鉴权、心跳、重连、前后台）

- 证据基线：`apps/shared/src/json-rpc-gateway.ts`、`apps/shared/src/json-rpc-channel.ts`、`apps/shared/src/gateway-liveness-policy.ts`、`apps/shared/src/reconnect-backoff.ts`、`apps/desktop/src/api/client.ts`、`apps/desktop/src/api/dial-readiness.ts`、`apps/desktop/src/api/canonical-protocol.ts`、`apps/desktop/src/app/gateway/hooks/use-gateway-boot.ts`、`apps/desktop/src/app/gateway/hooks/wake-recovery.ts`、`web/src/lib/gatewayClient.ts`、`web/src/lib/eventsFeedClient.ts`、`web/src/lib/events-reconnect.ts`。
- 重要：仓库无 iOS/Android 源码（见 `README.md`）；以下是 **Desktop/Web/shared** 的真实客户端行为，`mobile` 只是协议里已知的 `client.kind`。M3 需在 Swift/WebSocket 上复现。

## 1. 传输与鉴权

### 1.1 两条拨号路径

| 路径 | 何时出现 | 认证放置 | 证据 |
|---|---|---|---|
| **普通 WebSocket（legacy/浏览器式）** | URL 不带 `native_dial` | query 参数 `token`（loopback）或 `ticket`（gated）；由 `buildHermesWebSocketUrl` 拼 `wss://host/base/path?authParam` | `apps/shared/src/websocket-url.ts:161-177`；`web/src/lib/gatewayClient.ts:45-66`；`web/src/lib/api.ts:290-317` |
| **Canonical native dial** | URL 带 `native_dial`（本地 Desktop 用随机 nonce；浏览器托管的 Desktop 用 `native_dial=browser`） | **不带 query ticket**；WebSocket 子协议为 `hermes-gateway-v1` + `hermes-gateway-ticket.<ticket>`；ticket 从 URL 删除后放子协议 | `apps/desktop/src/api/canonical-protocol.ts:8-22`；`apps/desktop/src/lib/browser-transport.ts:688-725`；`apps/desktop/src/api/client.ts:640-645` |

- `openGatewaySocket` 是 Desktop 的 `socketFactory`：无 `native_dial` 直接 `new WebSocket(url)`；有 `native_dial` 必须带 ticket，否则抛 “Native gateway requires a fresh private ticket”；子协议数组为 `['hermes-gateway-v1', 'hermes-gateway-ticket.<ticket>']`（`canonical-protocol.ts:10-21`）。
- `native_dial=browser` 的浏览器托管 Desktop 仍走 canonical readiness，但**不是** Desktop-local authority：`desktopLocal = Boolean(dial) && dial !== 'browser'`（`client.ts:641-645`）。
- `native_dial` 也为 `backendKey` 归一化用：ticket/token 被移除，随机 nonce 归一化为 `native`，用于判断“同一后端”以及是否臂合 `client.hello`（`json-rpc-gateway.ts:197-213`）。
- **ticket 细节**：浏览器 gated 模式下 `/api/auth/ws-ticket` 每次 WS 连接都新取一张，单次使用、TTL 30s（`web/src/lib/api.ts:290-320`）；浏览器托管 Desktop 用 `/api/webapp/socket-ticket?socket=gateway`（`browser-transport.ts:688-716`）；Desktop 重连时明确“OAuth ticket 单次、短 TTL，缓存的 wsUrl 每次重连都已失效，必须重新 mint”（`use-gateway-boot.ts:570-582`）。**M3 绝不能缓存 wsUrl/ticket。**

### 1.2 `client.kind = mobile` 是已知身份

- `CanonicalClientIdentity` 只有 `name`、`version?`、`kind?`；`kind` 已知含 `desktop`、`webapp`、`tui`、`mobile`，其他也保留但不用于标签；只是归属/归因，不是权限（`apps/shared/src/gateway-contract.generated.ts:2218-2232`）。
- Desktop 的 `clientIdentity()` 见 `client.ts:577-583`；M3 应上报 `{name: "hermes-mobile", version: <app build>, kind: "mobile"}`，但**不要把 `kind` 当鉴权**。

## 2. `gateway.ready`：服务端先说话

- 服务端在 WS 打开后先发 `gateway.ready` 事件；事件形状由 `GatewayReadyPayload` 定义：`skin`、`change_events`、`replay_epoch`、`heartbeat?`、`session_authority?`、`reply_surface?`、`observe_computer?`、`skin_etag?`、`skin_profile?`、`profile_skins?`、`resumed_handshake?`（`gateway-contract.generated.ts:6650-6675`）。
- `GatewayEvent` 信封：`type`、`payload?`、`session_id?`、`seq?`、`replay_epoch?`、`replayEpoch?`（client-local）、`connectionId?`、`profile?`、`authority_epoch?`、`execution_generation?`、`admission_id?`、`replayed?`（`apps/shared/src/gateway-events.ts:57-83`）。
- 客户端处理 `gateway.ready` 的顺序：
  1. `channel.handshake()` 读 `reply_surface`；若没有 `resumed_handshake`，立刻发 `client.capabilities {server_requests:true}` + `client.capabilities {client}`（`json-rpc-channel.ts:795-805`）。
  2. 若 `resumed_handshake=true`，首帧发 `client.hello`（`json-rpc-channel.ts:807-828`）。
  3. 若 `heartbeat=true`，`startHeartbeat()`（`json-rpc-gateway.ts:710-712`）。
  4. 读 `replay_epoch`，`adoptReplayEpoch()`（`json-rpc-gateway.ts:714-718`）。
  5. `resumed_handshake` 为真则记住该 backend URL，供**下一次**重连臂合折叠；否则立刻 fan-out 延迟重放（`json-rpc-gateway.ts:699-708`）。
  6. Desktop 用 `gateway.ready.session_authority` 决定 canonical 线（`client.ts:1320-1326`）；`native_dial` 初始也会把 `canonical=true`，但 ready 是显式声明（`client.ts:645`、`canonical-protocol.ts:1-3`）。
- `reply_surface` 为真时，`prompt.submit` / `prompt.replace_queued` 若没显式 `surface`，channel 会补 `surface: 'desktop'`（`json-rpc-channel.ts:474-484`；Desktop 构造时 `replySurface:'desktop'`，`client.ts:1293-1298`）。M3 应声明/发送 `surface: 'mobile'` 还是沿用并不明确；**待真机/服务端确认**，不要随意发未知值（旧网关会拒绝未知 surface）。

## 3. 首帧：`client.hello` 折叠握手与 `-32601` 回退

### 3.1 正常折叠（新后端）

- 触发：`gateway.ready.resumed_handshake === true`。首帧**只发一个** `client.hello`，`params` 由 `helloParams()` 构造（`json-rpc-gateway.ts:909-949`）：
  - `capabilities: { server_requests: true, client?: {name, version?, kind?} }`（`client` 只取同步已知身份，`clientIdentitySync()`；异步身份先用 `client.capabilities {client}` 另发，`json-rpc-channel.ts:925-938`）
  - `watermarks: Record<sessionId, lastSeq>`（只包含当前 generation 需要重放的会话）
  - `replay_epoch?`（进程 epoch）
  - `session_epochs?: Record<sessionId, epoch>`（canonical 会话自己的 epoch）
  - `session_profiles?: Record<sessionId, profile>`（多 profile 复用 socket 时）
- `client.hello` 的请求超时 `REPLAY_REQUEST_TIMEOUT_MS = 10_000`（`json-rpc-gateway.ts:84-86`、`:352-357`；`json-rpc-channel.ts:207-220`）。
- 结果 `HelloHandshakeResult`：`capabilities_result?`、`open_requests?`、`per_session_replay?`、`skin_etag?`（`json-rpc-channel.ts:223-233`；契约 `SessionResumedResult`：`capabilities_result`、`skin_etag?`、`per_session_replay?`、`open_requests?`，`gateway-contract.generated.ts:6124-6155`）。
- 客户端收到后：`adoptCapabilities(result.capabilities_result)`，`hello.onResult(result)` 做 `applyHelloFold`（`json-rpc-channel.ts:807-814`；`json-rpc-gateway.ts:957-1011`）。`applyHelloFold` 对 `per_session_replay` 逐条走 `applyReplayWindow`（epoch/truncated/seq-gated），最后释放所有 held 帧；缺 window 的 held 会话也释放 barrier，避免读者永久等待（`json-rpc-gateway.ts:967-1010`）。
- `open_requests` 在 `client.hello` 结果里返回；`applyHelloFold` 不自己处理，channel 的 `settleResponse` 会在 `call.resolve` 前 `deliverOpenRequests`（`json-rpc-channel.ts:722-729`、`:669-682`）。所以 M3 必须在 resolve `client.hello` 之前把 `open_requests` 投给审批/追问 handler，且标记 `replayed:true`。

### 3.2 `-32601` / 超时回退（同 socket）

- `handshake()` 的 `client.hello` promise 失败分支：**不重拨**，调用 `hello.onUnsupported()`，然后 `probeCapabilities(transport)`（`json-rpc-channel.ts:807-826`）。
- `onUnsupported` 由 `JsonRpcGatewayClient` 绑定为 `fanOutDeferredReplay()`：清 `deferredReplay` 和定时器，若 generation 未变，则对当前 `replayHold` 的每个 session 发 `session.events.since`（`json-rpc-gateway.ts:883-897`；`fanOutDeferredReplay` 也用于 ready 未 advertise fold / fold 未在 10s 内回 ready）。
- `probeCapabilities` 发 `client.capabilities {server_requests:true}`（`json-rpc-channel.ts:839-847`）。所以回退序列是：`client.hello` 失败 → `client.capabilities {server_requests:true}` → 每会话 `session.events.since` → `client.capabilities {client}`（`announceClient` 在 hello 之前已独立发出，`channel.ts:828` 调用）。
- 回退后 `capabilities_result` 的 flags 仍通过 `adoptCapabilities` 生效（`json-rpc-channel.ts:849-873`）；`client` 身份仍在独立调用里。
- 单测明确覆盖：`json-rpc-gateway-handshake.test.ts:164`（-32601 同 socket 回退）、`:193`（未 advertise 的 legacy fan-out）、`:216`（hold live frames）、`:489`（fold-armed 但 ready 不来）。M3 应把这些作为 conformance。

### 3.3 没有 `resumed_handshake` 的 legacy 序列

- `handshake()`：`if (!hello || ready.payload?.resumed_handshake !== true)` → `probeCapabilities` + `announceClient`（`json-rpc-channel.ts:800-805`）。
- `startReplay()` 在 socket open 时就执行（`gateway.ts:514-518`）：若没有 `helloBackendUrl`（从未见过 fold）则立刻 `fetchHeldSessions`（`gateway.ts:818-837`）。
- `client.capabilities` 支持两种调用：`{desktop_local:true}`（仅 Desktop local，attach 时立即发，独立调用，旧后端只拒绝这一条 4000，不影响 `server_requests`；`channel.ts:444-449`）；`{server_requests:true}`（所有客户端）；`{client}`（身份，单独调用，`channel.ts:925-938`）。
- `gateway.ready.heartbeat` 只有为真才启动心跳；旧后端没有该字段则不发 `gateway.ping`，避免 `-32601` 被误判为死（`gateway.ts:710-712`；`channel.ts:940-945`）。

## 4. 能力声明与语义

- `client.capabilities` 的结果 `ClientCapabilitiesResult`（`gateway-contract.generated.ts:2256-2270`）：`server_requests: string[]`、`declines_not_shown?`、`canonical_clarify_batch?`、`client_activity?`、`client_activity_connection?`、`project_sessions_paging?`、`device_bridge?`、`device_bridge_profiles?`、`device_bridge_connections?`、`device_bridge_allowlist?`。
- 客户端采用：`backendCountsDeclines`、`backendClarifyBatch`、`backendClientActivity`、`backendClientActivityConnection`、`backendProjectSessionsPaging`、`backendDeviceBridge*`（`channel.ts:850-873`）。M3 只应启用自己真正支持的 flag；`decline` 只在 `declines_not_shown` 为真时发（`channel.ts:624-628`）。
- **`server_requests: true` 是硬承诺**：后端据此知道该客户端能回答 server→client 请求；不发，后端会把客户端当成“不能回答的旧客户端”，clarify/approval 等会立即失败而不是等超时（`channel.ts:831-838` 注释）。M3 如果不实现审批/追问，就不要声明；但产品需要审批/追问，应实现后再声明。
- `client.hello` 折叠握手是**升级路径**，不是替代：`capabilities_result` 形状与 `client.capabilities` 相同，`adoptCapabilities` 共用（`channel.ts:809-812`、`:849-873`）。

## 5. 请求管理、超时与取消

- 每个请求：客户端生成 `id`（`r{n}`/`w{n}`/`e{n}` 前缀由调用方设；`channel.ts:503`、`gateway.ts:326`）；放入 `pending` map；每调用可带 `timeoutMs` 与 `AbortSignal`（`channel.ts:486-564`）。
- 默认超时：`DEFAULT_REQUEST_TIMEOUT_MS = 120_000`（shared 默认，`gateway.ts:72`；Desktop 用 30s 作为默认，`client.ts:58`）。`prompt.submit` 用 `PROMPT_SUBMIT_REQUEST_TIMEOUT_MS = 1_800_000`（30 分钟），因为 submit 是异步 ack、不是 turn 完成（`client.ts:59-67`）。`approval.respond` 用 330_000（`prompts.ts:670-679`）。`session.events.since` 用 10_000（`gateway.ts:86`）。连接 open 超时 15_000（`gateway.ts:87-90`）。
- 超时文案包含配置秒数，便于区分默认/覆盖（`channel.ts:525-535`）；M3 应保留“method + timeout”错误语义。
- `AbortSignal` 只取消本地 pending；**服务端取消是单独 RPC**（`channel.ts:542-552` 注释）。M3 的“取消上传/取消请求”不能假设服务端停止。
- 响应/错误：`JsonRpcGatewayError{code,data}`；`settleResponse` 在 `frame.error` 时 reject（`channel.ts:703-729`）；无 id 的 error 进 `onUncorrelatedError`（`channel.ts:770-774`）。
- server→client 请求（legacy）：
  - `deliverRequest` 依次尝试 handler；返回 `false` 才继续；全部拒绝则回 `-32601`；handler 抛异常回 `-32603`（`channel.ts:590-667`）。
  - `respond` 幂等且“第一次成功发送者赢”；`respond` 返回 `false` 表示没发出去（socket 不绑定或 send 抛），卡应留在 UI 上，后续可重答（`channel.ts:44-68`、`:590-629`）。
  - `decline()` 只有 `declines_not_shown` 为真才发 4404，用于“这个窗口不显示该 session”的 window-owned 请求（`channel.ts:624-628`）；审批/追问不属于 window-owned，桌面不 decline（`server-requests.ts:122-138`）。
- `session.resume`/`session.activate`/`session.events.since` 响应里的 `open_requests` 由 channel 自动重投（`channel.ts:669-682`、`:722-729`）。M3 要保证重投时 id 不变、handler 能幂等处理（卡已存在就更新，不再弹 native 通知，`server-requests.ts:297-306`）。
- 请求层与连接代际：`requireConnectionGeneration` 防止旧连接的结果写回新连接；`client.ts:1148-1152`、`:927-947`。

## 6. 心跳、liveness、超时

### 6.1 常量

| 项 | 值 | 来源 |
|---|---|---|
| 心跳间隔 | 15s | `json-rpc-channel.ts:249` |
| 心跳 deadline | 45s | `:250` |
| 最大未回 ping 数 | 8 | `:251` |
| `gateway.ping` 探针预算 | 5s | `gateway-liveness-policy.ts:44-46` |
| 有工作时的可容忍失败 | 2 次 | `:62-63` |
| 延迟重探间隔 | 3s | `:65-66` |
| 连接 open 超时 | 15s | `json-rpc-gateway.ts:87-90` |
| `client.hello`/replay 超时 | 10s | `:84-86` |
| 默认 RPC 超时 | 120s（Desktop 30s） | `:72`；`client.ts:58` |
| `prompt.submit` ack 超时 | 1800s | `client.ts:59-67` |
| `approval.respond` 超时 | 330s | `prompts.ts:670-679` |
| 重连 base/cap | 300ms / 15s | `reconnect-backoff.ts:27-40` |
| 稳定 open 判定 | 5s | `:33-38` |
| forced wake 合并窗口 | 15s | `use-gateway-boot.ts:177` |
| 重连失败 5 分钟才升级 toast | 300s | `:163` |

### 6.2 心跳逻辑

- 启动条件：`gateway.ready.heartbeat === true`（`gateway.ts:710-712`）；`startHeartbeat()` 先清旧定时器、设 `lastLivenessAt=now`，`heartbeatIntervalMs<=0` 或 deadline<=0 时直接返回（`channel.ts:946-954`）。
- 每个 interval 发 `{"jsonrpc":"2.0","id":"heartbeat-N","method":"gateway.ping","params":{}}`；`outstandingPings` 限制 8 个（`channel.ts:1021-1037`）。
- 桌面/Web 的 `heartbeatLiveness` 是 `any-inbound`：`handleFrame` 收到任何帧就 `recordLiveness()`（`gateway.ts:348-351`；`channel.ts:753-755`）。默认 `response`：只有 pong 或我们请求的响应算活（`channel.ts:160-168`、`:702-714`）。
- `unanswered = lastPingAt > lastLivenessAt`；`now - lastLivenessAt >= deadline` 时若没有“本地 tick 迟到”则 `failHeartbeat`，若有迟到则给一次 grace probe（`channel.ts:970-999`）。
- **stall probe**：有未回 ping、有 `pending` 请求、且静默 ≥1 个 interval 时，发 `gateway.ping` 5s 探针；`-32601` 视为活着；失败按 `decideLivenessForceClose`：有 working session 且失败 <2 → 延迟 3s 重探；否则断开（`channel.ts:1001-1019`、`:1059-1155`；`gateway-liveness-policy.ts:99-109`）。
- `workingSessionCount` 是“当前有 turn 在跑”的信号；缺失则默认 0，第一次失败就断（`gateway.ts:58-66`、`:338`；`channel.ts:169-184`）。**M3 必须把“有 turn 在跑/有 pending 请求”作为保护条件，否则长工具静默会误杀健康连接。**
- `heartbeat=false` 的旧后端不启动心跳；`-32601` 还可能是旧后端不支持 ping，任何探针失败若 `error.code === -32601` 都算活着（`gateway-liveness-policy.ts:47-53`；`channel.ts:1106-1113`）。

## 7. 重连、退避、状态机

### 7.1 共享客户端状态

- `ConnectionState = 'idle' | 'connecting' | 'open' | 'closed' | 'error'`（`json-rpc-gateway.ts:19`）。
- `connect()`：拒绝非 `ws://`/`wss://` 字符串；已 open 或 connecting 则直接返回；换 backend 清 `helloBackendUrl`；`setState('connecting')`；建 socket；挂 message/close/open/error；`open` 时 `channel.attach`、`startReplay`、`setState('open')`（`gateway.ts:422-596`）。
- 错误/关闭：
  - socket `close` → 若 `onSocketClose` 返回 true 则拦截；否则 `dropSocket(GatewayTransportError('disconnected', ...))`，`cancelReplay(false)`、`channel.detach`、`setState('closed')`（`gateway.ts:475-491`、`:1279-1287`）。
  - `connect` 打开前 error → `setState('error')`，reject `GatewayTransportError('unreachable', ...)`（`:525-535`）。
  - 打开前 close（4401/4403 等）→ 若未拦截则 `setState('error')`，reject 带 code/reason（`:537-562`）；`connectTimeoutMs` 到 → close socket、`setState('error')`（`:568-594`）。
  - `invalidate()`：先 `dropSocket` 再 close，保证同步 close 事件不会再跑默认路径（`:622-645`）。
- 注意：连接层不主动重连；重连由 owner（Desktop boot/secondary）负责，`dropSocket` 只把状态置 `closed`。

### 7.2 Desktop 的 owner 层

- **DialReadiness**：public dial 要等本 socket 的第一个 `gateway.ready` 才算 ready，超时 15s；native dial 立即 ready。ready 前 `connectionState` 的 `open` 被改成 `connecting`，state 订阅者也按住，避免“socket 开了但协议未协商”被重连 ladder 当健康（`dial-readiness.ts:11-13`、`:61-108`、`:125-165`；`client.ts:603-608`）。
- `ready` 时 `adoptReady(generation, select)` 在通知订阅者前选线（canonical/legacy），later frame 不会翻线（`dial-readiness.ts:90-98`；`client.ts:1320-1326`）。
- 主连接重连：`use-gateway-boot.ts:502-704` 的 `attemptReconnect`：反序列化 descriptor、`revalidateConnection`（有超时）、重新 mint wsUrl、`gateway.connect`、重置 tile runtime/busy 状态、refresh config/sessions；失败记录 reauth/backoff；5 分钟仍失败升级 toast（`:652-690`）。
- 退避：`scheduleReconnect` 使用 `reconnectBackoffDelayMs(reconnectAttempt)`（300ms 起、15s cap、全抖动），每次 +1；成功 open 且稳定 5s 才 `resetReconnectBackoff()`（`use-gateway-boot.ts:706-728`、`:1262-1304`；`reconnect-backoff.ts:27-58`）。
- secondary socket 同样：`scheduleReconnect` 用 `reconnectBackoffDelayMs(entry.reconnectAttempt)`；`offState` 在 `closed/error` 且 `wantOpen` 时调度重连；`gateway.ready` 记录 wire（`store/gateway.ts:700-713`、`:831-863`）。
- 唤醒探测：`reconnectNow` 若 `gatewayOpen()` 先 `wakeRecovery.probeLiveness()`；`dead` 时 `gateway.close('wake probe...')`；未开则 `attemptReconnect(..., 'wake')`；`forceOpenSocket` 会强制关闭重拨 secondary（`use-gateway-boot.ts:730-760`、`:1354-1375`）。
- `wakeRecovery`：probe 有 `alive/dead/deferred/stale`；`-32601` 算 alive；有 working 时第一次失败 `deferred` 并 3s 后重探；连续 2 次失败 `dead`；token 绑定 `socketGeneration`+`routeEpoch`；route 变化/socket 关闭会作废旧 probe；`noteWakeWhileReconnecting` 合并 paired focus/visibility（`wake-recovery.ts:174-371`、`:427-466`）。
- 触发信号：`window.online`、`document.visibilitychange`（visible）、`window.focus`、`desktop.onPowerResume`；forced wake 15s 合并（`use-gateway-boot.ts:1354-1375`、`:1527-1542`）。
- 后端进程退出：`onBackendExit` 在 boot 中 fail overlay，否则 toast 并给 restart；`noteBackendExited` 清状态（`use-gateway-boot.ts:1599-1640`）。
- `onSocketClose` 可拦截状态转换；Web `GatewayClient` 在 loopback+stale token 时触发页面 reload（`web/src/lib/gatewayClient.ts:37-41`）；Desktop 仅记 log 返回 false（`client.ts:1303-1311`）。

### 7.3 Web 的差异（不要直接照抄）

- Web ChatSidebar 的 JSON-RPC sidecar 用 `GatewayClient`（继承 shared，无特殊 heartbeat override，默认 15/45s；`web/src/lib/gatewayClient.ts:31-66`）；连接失败有 5 次自动重拨、250ms→3s 退避（`web/src/components/ChatSidebar.tsx:70-80`、`:320-370`）。
- Web 的 `/api/events` 订阅 socket：`EventsFeedClient` 关闭心跳（`heartbeatIntervalMs:0`/`heartbeatDeadlineMs:0`）、关闭 replay（`replay:false`）、`connectTimeout 15s`；重连 1s→2s→…→30s **确定性**、最多 15 次；close 1000 不重试，4401/4403 视为认证终止（`web/src/lib/eventsFeedClient.ts:23-76`；`web/src/lib/events-reconnect.ts:11-50`）。
- Web ChatPage 的聊天本体是 xterm PTY（`/api/pty`）不是 JSON-RPC（`web/src/pages/ChatPage.tsx:1-21`、`:1235-1283`）；有 PTY 专属 ticket/keepalive/connecting timeout/resume sanitizer。M3 **不要**把 PTY 的重连/输入/normalize 逻辑搬到原生聊天。

## 8. 前后台 / 页面处理

- Desktop 在 `visibilitychange`→visible、`focus`、`online`、`power-resume` 时主动探测/重连；`forced` 重连 15s 合并（`use-gateway-boot.ts:1354-1375`、`:1527-1542`）。
- `use-message-stream` 在 `visibilitychange` visible 或 `focus` 时 flush queued deltas；hidden renderer 的 rAF 会停，必须显式 flush（`use-message-stream/index.ts:701-728`）。
- 后台 socket 的保留策略：有 working/needs-input session 的 profile、活跃 profile、打开 tile 的 profile 保留；其余 prune；每 60s 重算（`use-gateway-boot.ts:1544-1596`）。
- 断开不结束 turn：secondary 的 deferred lease 注释明确“transport drop 不 settle running turn；lease 保持 route 存活以重放/接 terminal event”（`store/gateway.ts:856-861`）。主连接在 5 分钟内不会因一次断线弹失败（`use-gateway-boot.ts:163`、`:652-690`）。
- Web：ChatPage 在 `document.hidden`/非活跃时暂停 PTY 重连，回页面时再试（`web/src/pages/ChatPage.tsx:1150-1164`）；`/api/events` 有独立重试/横幅。

## 9. 对 M3 的直接含义

1. **实现两条握手**（fold + legacy），在 ready 后按能力选线；`client.hello` 失败/超时**同 socket**回退，不重拨。
2. **不要缓存 ticket/wsUrl**；每次重连重新 mint；若移动端不走 `native_dial` 子协议，就走 query ticket/token 的 legacy 传输（需真机确认服务端对 mobile 的 ticket endpoint）。
3. **`gateway.ping` 心跳 + `any-inbound` + 有工作时延迟探针**要可按 mobile 后台场景调整：iOS 挂起回前台先 probe，若 45s 内无入站且未回 ping，直接重建；不要让后台挂起误触发重连风暴。
4. **状态机对外只暴露 5 态**，但内部要分：transport state、dial readiness、reconnect attempt、reauth、wake probe；UI 上“正在连接/已连接/离线/需要登录/版本/服务不可达”应区分（M1 `02` 的六类状态）。
5. **登录过期处理**：`GatewayReauthRequiredError`（`websocket-url.ts:23-37`）应触发明确的重新登录，而不是无限重连；`gateway.ts:59-64` 已给出“session expired”错误文案。M3 可参考。
