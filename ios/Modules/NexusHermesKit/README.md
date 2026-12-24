# NexusHermesKit（M3 批次 1：协议、传输、鉴权核心）

Foundation-only 核心包，不依赖 SwiftUI / NexusCore。`Package.swift` 为 swift-tools-version 5.9、iOS 16 + macOS 13、Swift 5 语言模式。`NexusHermesKitUI` 与 Sessions/Messages/Capabilities 状态机留待 M4/后续批次。

## 测试（本机 Linux / macOS）

```bash
source /opt/data/toolchains/swift-env.sh   # 本机 Swift 6.1.2（含 LD_LIBRARY_PATH）
cd ios/Modules/NexusHermesKit
swift test
# 或只跑某类：swift test --filter ProtocolTests / GatewayClientTests / HTTPTests / AuthTests
```

CI 构建前置门禁通过 `ios/run-core-tests.sh` 同时运行 `NexusSelfTest` 与 `swift test --package-path Modules/NexusHermesKit`；结果写入 `ios/toolchain.txt` 随现有 IPA artifact 上传。

## 公共 API 摘要

### Protocol（`Sources/NexusHermesKit/Protocol/`）

- `JSONValue`：无损 JSON 值（null/bool/int/double/string/array/object），未知字段原样保留；`encodedString` / `decoded(_:)` 便捷编解码。
- `RPCID`（number/string）、`JSONRPCRequest`、`JSONRPCResponse`、`JSONRPCError`、`JSONRPCInbound`（request/response/notification/invalid）、`JSONRPCCodec`（newline-delimited 编解码；未知请求保留 `raw`）。
- `GatewayMethod`：`gateway.ping`、`client.hello`、`client.capabilities`、`runtime.describe`、`session.create/resume/detach/list/transcript/events.since/interrupt/steer/redirect/mutate`、`prompt.submit/cancel/background`、`approval.respond`、`clarify.respond`。
- 参数/结果模型：`SessionCreateParams`、`SessionResumeParams`、`SessionDetachParams`、`SessionListParams`、`SessionTranscriptParams`、`SessionEventsSinceParams`、`SessionInterruptParams`、`SessionSteerParams`/`SessionRedirectParams`、`SessionMutateParams`、`PromptSubmitParams`、`PromptCancelParams`、`PromptBackgroundParams`、`ApprovalRespondParams`、`ClarifyRespondParams`；`SessionSnapshot`、`SessionListResult`、`SessionEventsResult`、`SessionHandleResult`、`AdmissionStatus`、`CorrectionAck`、`RuntimeDescribeResult`、`ClientHelloResult`、`ClientHelloParams`、`ClientCapabilitiesParams`、`PromptResponseResult`、`SessionMutateResult`。
- `GatewayEvent`（type/sessionID/seq/payload/raw）+ `GatewayEventKind` 类型化核心事件：`message.start/delta/interim/complete`、`reasoning.delta`/`thinking.delta`/`reasoning.available`、`tool.start/complete/progress/generating/output_risk`、`approval.cancelled`、`request.cancel`、`session.replay_gap`、`background.complete`/`btw.complete`、`error`、`status.update`、`session.title`、`notification.show/clear`；未知/畸形事件降级为 `.unknown(type:payload:)` 并保留 `raw`。
- `ServerRequest`（`approval`/`clarify` 类型化访问器 `approval`/`clarify`；未知方法保留 `method`/`params`/`raw`）、`ApprovalRequest`、`ClarifyRequest`、`ServerRequestReply`、`ServerRequestHandler`。

### Transport（`Sources/NexusHermesKit/Transport/`）

- `WebSocketEngine` / `GatewaySocket` / `WebSocketFrame`：可替换抽象；`URLSessionWebSocketEngine` 为生产实现（iOS/macOS 与 Swift 6.1.2 Linux 均编译；Linux 显式 `Connection: Upgrade`，子协议经 `Sec-WebSocket-Protocol` 头，wss/子协议/大帧仍以系统实现为准）。
- `GatewayConnectionConfiguration`（`serverURL` + `GatewayAuth` `.token`/`.ticket`/`.none`，生成 `wss://…/api/ws`，`redactedDescription` 脱敏）。
- `GatewayClient`（actor）：`connect()`/`disconnect()`、`request(method:params:timeout:)`（泛型 Encodable 重载）、`events() -> AsyncStream<GatewayEvent>`、`stateUpdates() -> AsyncStream<GatewayConnectionState>`、`respond(to:result:)`。
  - 请求 id 自增与 pending 对应、默认 120s 超时、`approval.respond` 300s（`GatewayClient.requestTimeout(for:)`）、取消/断线失败所有 pending。
  - 15s `gateway.ping` 心跳、45s 无入站判死；退避 `ReconnectBackoff`（300ms–15s full jitter、300ms base、稳定 5s 重置）、状态机 `idle/connecting/open/reconnecting/closed/failed`。
  - 服务端→客户端请求：有 `serverRequestHandler` 则回调，未处理自动回 `-32601`；服务端请求 id（字符串/数字）原样回复。
  - 日志只输出脱敏 URL/状态/方法名（`SecretRedactor`）；不打印 token/ticket。
  - `GatewayClient+Methods.swift` 提供全部 18 个业务方法的类型化调用（`sessionCreate`…`clarifyRespond`）。
- `HTTPClient`：`baseURL` + `Bearer`/`sessionToken`（`HTTPAuth`）、GET/POST/PUT/DELETE、JSON 编解码、`uploadMultipart`、`sse()`（`HTTPStreamingTransport`，`URLSessionHTTPTransport` 用 `URLSessionDataDelegate` 增量读取；Linux 无 AsyncBytes）、超时/取消、统一 `NexusHermesError` 分类（401/403/404/409/429/5xx/网络/解码/取消）。`HTTPTransport` 可注入测试替身。
- `LineFramer`：跨 WebSocket 帧/多帧/CRLF/大帧/跨帧 UTF-8 分帧；`MultipartFormData`；`SSEParser`/`SSEEvent`。

### Auth（`Sources/NexusHermesKit/Auth/`）

- `Credentials`（serverURL、sessionToken、accessToken、refreshToken、tokenType、provider、userID、loginID、expiresAt、issuedAt；`isExpired(now:leeway:)`、`bearerToken`、`redactedSummary`）；`NativeTokenResponse`、`WSTicket`、`PasswordLoginResult`、`NativeLogoutResult`。
- `CredentialStore` 协议、`InMemoryCredentialStore`（测试）、`KeychainCredentialStore`（`#if canImport(Security)`，iOS/macOS Keychain，`AfterFirstUnlock`；Linux 不编译）。
- `ServerTokenProviding` / `StaticTokenProvider`；`AuthSession` actor：加载/保存/清理凭据、过期刷新（单飞）、`bearerToken()`、`requestWSTicket()`（401 时刷新后重试一次）、`exchangeCode`、`logout`、`redactedSummary`。
- `HermesAuthClient`：`POST /auth/native/token`、`/auth/native/refresh`、`/auth/native/logout`、`POST /api/auth/ws-ticket`、预留 `POST /auth/password-login`；`makeAuthorizationRequest`（`GET /auth/native/authorize`）。
- PKCE：`PKCE`（S256，纯 Swift SHA-256，Linux/macOS 一致）、`PKCEPair`、`LoopbackRedirectURI`、`NativeOAuth.makeAuthorizationRequest/parseCallback`、`SHA256`。

### 错误/日志（`Support/`）

- `NexusHermesError`：HTTP 401/403/404/409/429/5xx、网络、解码、超时、取消、未连接、JSON-RPC code/message/data、鉴权、协议、平台不支持、未知；HTTP 与 WS 共用。
- `GatewayLogger`、`RedactingLogger`、`SecretRedactor`（URL/token/ticket/Authorization 脱敏）。

## 范围与限制（M3 批次 1）

- 不包含 `NexusHermesKitUI`、Sessions/Messages 状态机 reducer、持久化缓存、模型/工具能力目录实现；对应目录仅有占位说明。
- 未在真实 Hermes Gateway 上做握手/鉴权联调：wss/TLS、实际子协议协商、ping-pong、分片/大帧在 Linux 未实测；macOS/iOS 走系统 `URLSessionWebSocketTask`。
- `gateway.ready` 的折叠握手（`client.hello`）与 `client.capabilities` 仅提供类型化方法，不自动执行握手；由后续会话层实现重放/恢复顺序。
- 测试只使用合成数据；不读写真实 token/会话/密钥。
