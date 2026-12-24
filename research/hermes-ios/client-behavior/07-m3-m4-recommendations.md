# 07 · 给 M3（实现）与 M4（验证）的直接建议

- M3 假设：iOS 原生实现（Swift + `URLSessionWebSocketTask` / `URLSession`），不引入 WebView/PTY；需要接 Hermes gateway Webapp/listener。
- M4 假设：协议/状态/本地化的验证与真机验收；不是再写一份桌面 UI。
- 结论：**照抄协议语义与不变量，重写传输/存储/系统集成；不要照抄 Web PTY、Electron 桥、Desktop 的 provider key 直连。** 能用官方 shared/desktop 测试向量验收的，就不要靠真机猜。

## 1. 推荐架构（分层）

```mermaid
flowchart TB
    A[ConnectionManager\nstate/ticket/heartbeat/backoff] --> B[JsonRpcChannel\nrequests/timeouts/server requests]
    B --> C[GatewaySessionClient\nhello/capabilities/seq/replay]
    C --> D[EventRouter\nsession routing/execution fence]
    D --> E[SessionStore\nmessages/inflight/queued/prompts]
    E --> F[UI\nSwiftUI views]
    E --> G[Outbox/Journal\nsubmission_id/retry]
    E --> H[PromptStore\napproval/clarify]
    B --> I[REST Client\nsessions/models/skills/mcp/cron/audio]
    H --> J[NSE/Notifications\nAPNs/Live Activity]
    G --> F
```

- `ConnectionManager`：独立 actor；负责 ticket 获取、WS 握手、`gateway.ready`、`DialReadiness`、心跳、退避、前后台 probe；不把 UI 状态直接绑到 socket。
- `JsonRpcChannel`：请求 id/pending/timeout/abort；server→client request handler registry；`respond/fail/decline` 幂等；错误码 `-32601/-32603`。
- `GatewaySessionClient`：`client.hello` 折叠 / `client.capabilities` / `session.events.since`；per-session watermark/epoch；held frames；`session.replay_gap`。
- `SessionStore`：服务端 snapshot + 乐观行 + journal + 持久化 transcript 缓存；合并规则照 02。
- `PromptStore`：approval/clarify 的队列、`prompt_id`/`execution_generation`、legacy server request 映射、多端 settled。
- 不要把桌面 store 的耦合（nanostores/React/Electron IPC）搬过来；把不变量写成 Swift 纯值类型/actor，便于测试。

## 2. 照抄 / 适配 / 不要照抄

| 行为 | M3 决策 | 证据/说明 |
|---|---|---|
| `gateway.ready` 能力探测、`client.hello` 折叠、`-32601` 同 socket 回退、`client.capabilities` 声明 | **照抄** | `json-rpc-channel.ts:795-847`；`json-rpc-gateway.ts:883-949`；无此则新后端功能/重放无法正确 |
| 每 session `seq` 水位、epoch、replay hold、`snapshot_required`/`truncated`/`replay_gap` | **照抄** | `json-rpc-gateway.ts:697-1261`；`lifecycle.ts:338-383` |
| `gateway.ping` 15s/45s、any-inbound、5s probe、有工作延迟 2 次、3s 重探、`-32601` alive | **照抄，适配 iOS 后台** | `json-rpc-channel.ts:940-1155`；`gateway-liveness-policy.ts:99-109`；iOS 后台挂起回前台先 probe |
| 重连退避 300ms–15s 全抖动、稳定 open 5s 重置、forced wake 15s 合并 | **照抄** | `reconnect-backoff.ts`；`use-gateway-boot.ts:706-728`、`:1354-1375` |
| 每次重连重新 mint ticket；不缓存 wsUrl | **照抄** | `web/src/lib/api.ts:290-317`；`use-gateway-boot.ts:570-582` |
| `session.resume`/`activate` 的 `inflight`/`queued`/`open_requests`/`pending_approval` 合并 | **照抄语义，重写合并** | `use-session-actions/utils.ts:864-1158`；`restore-pending-*.ts` |
| 乐观消息 `submission_id` + `user_row_id` + journal + 幂等重试 | **照抄语义** | `submit.ts:1423-1500`、`:1620-1699`；`optimistic-user-dedup.ts` |
| `turn_id/segment/offset` delta 去重、`message.interim` seal、final 折叠 | **照抄** | `segment-identity.ts`；`collapse-duplicate-final.ts` |
| tool `start/progress/complete/generating` 归并、`tool_id` 归属、重投检测 | **照抄** | `tool-parts.ts:347-652`；`tools.ts` |
| Stop turn-only、`hold_queue`、`prompt.resume_queue`、queue verbs | **照抄语义** | `stop-turn.ts`；`discard-lost-prompt.ts` |
| 审批/追问双传输、`prompt_id`/`execution_generation`、多端 settled | **照抄** | `client.ts:218-320`；`prompts.ts:662-745`；`clarify.ts` |
| 会话搜索/列表 REST、分页、`/api/sessions/search` | **照抄端点，适配 UI** | `api/sessions.ts:144-208`、`:657-669`、`:692-785` |
| 模型/技能/MCP/插件/定时/语音 REST/RPC | **照抄端点/权限 scope** | 03 第 5 节 |
| 语音 TTS/STT/Live voice | **适配，走 host relay** | `api/system.ts:266-367`；**不要** `voice-client-direct` 的 provider key 下发 |
| 会话/文件附件 | **优先 canonical `prompt.submit.attachments`**；legacy 用 `image.attach_bytes`/`file.attach` | `submit.ts:1419-1428`；`use-prompt-actions/index.ts:120-299` |
| 通知/APNs/Live Activity | **适配（仅移动端系统）** | `native-notifications.ts` 仅作语义参考；APNs/E2E 按 M1 文档；Live Activity 只传 counts/times/keyed ids |
| Web ChatPage 的 PTY/xterm/`/api/pty` | **不要照抄** | `web/src/pages/ChatPage.tsx:1-21`；移动端用原生聊天 |
| Web `/api/events` 订阅重连（15 次、确定退避、无心跳） | **不要照抄到主连接** | 它只服务侧栏；主连接按 shared 15s/45s/抖动 |
| Web `localStorage` locale / 默认 en | **不要照抄** | `web/src/i18n/context.tsx:42-98`；iOS 跟随系统/App 设置 |
| Desktop `desktop_local`/`userDevice`/`device_bridge`/`device.*`/`window.read`/`preview.act`/`theme.*` | **不要照抄** | Electron/桌面专属（`client.ts:585-590`；`server-requests.ts:122-138`）；移动端无这些能力 |
| Desktop `voice-client-direct` | **不要照抄** | provider key 进 renderer memory（`voice-client-direct.ts:1-16`） |
| Desktop `source:'desktop'` 的 `session.create`/`reply_surface` | **适配** | `canonical-protocol.ts:613-627`；`session.create` 的 `source`/`surface` 需按服务端对 mobile 的接受度确认（#173266） |
| `LocaleSurface:'desktop'` 语言包 | **不要照抄** | 无 `mobile` surface（`gateway-contract.generated.ts:2200`）；iOS 自带 String Catalog |

## 3. 建议实现顺序（每步可独立验收）

### Phase A：传输与握手（先能连、能重连）
- 实现 ticket provider（POST endpoint 由移动端/服务端确认）、WS 子协议/query 二选一（按真机确认；不要假设 `native_dial` 可用）。
- `gateway.ready` 解析；`client.hello` + `-32601`/超时同 socket 回退；`client.capabilities {server_requests:true}`、`{client}`。
- `gateway.ping` 心跳 + stall probe + any-inbound；重连退避/稳定 open；前后台 probe。
- **验收**：`json-rpc-gateway-handshake.test.ts`（折叠、回退、hold、truncated、拒绝、open_requests、不回拨）；`json-rpc-channel.test.ts`（timeout/abort/heartbeat/stall/server request 错误）；`json-rpc-gateway-connect.test.ts`（失败分类/close 码）。

### Phase B：会话与事件（能正确打开/恢复/流式）
- `session.activate`/`session.resume`；REST 会话列表/分页/search；`inflight/queued` 合并。
- per-session seq/replay/epoch；`session.replay_gap` → 权威 resume；`session.events.since` 与 `client.hello` 两条重放。
- `message.start/delta/interim/complete` + `turn_id/segment/offset`；tool 归并；`notification.show/clear`/`error` 清理。
- **验收**：`json-rpc-gateway-replay.test.ts`；`segment-identity-replay.test.tsx`；`replay-gap.test.tsx`；`interim-redelivery.test.tsx`；`duplicate-completion.test.tsx`；`redelivered-tool-events.test.tsx`；`optimistic-user-dedup.test.ts`；`restore-pending-approval/clarify.test.ts`；`resume-*.test.ts`。

### Phase C：发送/停止/队列/审批/追问（交互正确）
- `prompt.submit` + `submission_id` + journal + receipt；busy 配置/queue/steer/redirect；Stop + hold_queue + resume_queue；queue cancel/replace/steer。
- legacy server request + canonical prompt event 双路径；`prompt_id`/`execution_generation` 校验；多端 settled；超时。
- **验收**：`use-prompt-actions/*` 相关单测逻辑移植；`canonical-protocol` 的 prompt 响应/生成校验；人工双客户端并发审批测试；`approval.request/cancel` 超时测试。

### Phase D：管理面 + 语音/附件 + 本地化
- 模型/技能/MCP/插件/定时/配置 REST/RPC；profile/connection scope。
- 附件：canonical `attachments` 优先，legacy `file.attach`/`image.attach_bytes` fallback；上传进度/取消/大小限制。
- 语音：host relay `/api/audio/*`；语音消息 vs Live voice；STT provider/语言；不要 client-direct。
- String Catalog：主 App + 5 个 target；lint；zh-Hans 冒烟。
- **验收**：端点契约测试 + 真机补充（APNs/Live Activity/麦克风/中文/分享扩展/Device Access）。

## 4. 官方测试向量 → M4 验收建议

| 官方文件 | 要移植/模拟的场景 | 移动端断言 |
|---|---|---|
| `apps/shared/src/json-rpc-gateway-handshake.test.ts` | 折叠一次往返；`-32601` 同 socket 回退；无 advertise 的 legacy fan-out；hold live 帧；truncated 折叠；拒绝 cursor；open_requests；capability 采纳；client label 只一次；fold 无 ready；受控超时 | 连接 mock server 发送 ready/hello/错误帧；断言请求方法序列、无重拨、open_requests 顺序、capabilities 生效 |
| `apps/shared/src/json-rpc-gateway-replay.test.ts` | watermark、重放、live race hold、truncated、snapshot_required、epoch、cursor 淘汰、replay 失败重启 | 用 fake WS 注入 seq/epoch；断言不重复、不丢、gap 触发重新 resume |
| `apps/shared/src/json-rpc-channel.test.ts` | 请求超时/abort、any-inbound/response、迟到 tick grace、server request 分发/异常/-32601、open_requests | 用 fake timer 验证 15/45s、5s probe、2 次失败、`-32601` alive、handler 异常 -32603 |
| `apps/shared/src/json-rpc-gateway-connect.test.ts` | open 前 close/error、连接超时、socketFactory 抛错 | 状态不卡 `connecting`；错误文案含 code/reason；后续可重连 |
| `apps/desktop/src/app/session/hooks/use-message-stream/segment-identity-replay.test.tsx` | superseded attempt 重发 start/narration；真正重复 commentary 保留 | 段去重、不吞新段 |
| `.../replay-gap.test.tsx` | 活跃/tile 的 replay_gap 重 resume，保留 owner/draft | 只重 resume 受影响会话；不丢草稿 |
| `.../interim-redelivery.test.tsx` | 旧 interim 重放/空白归一/不同前缀 | 一个 bubble，不吞新 commentary |
| `.../duplicate-completion.test.tsx` | tool-interim 相同 completion；不同 segment/用户边界/失败 | 只 settle 一次，保留所有已完成调用 |
| `.../redelivered-tool-events.test.tsx` | tool.start/complete 重投、同 args/result | 不重复画 tool 行 |
| `.../optimistic-user-dedup.test.ts` | submissionId、同文本重复、content_refused、rowId、truncate page | 乐观行只被对应的 stored 行替换 |
| `.../restore-pending-approval.test.ts` / `restore-pending-clarify.test.ts` | resume 的 pending/open_requests、过期快照、新请求竞态 | 审批/追问卡正确恢复/清除，不误清 |
| `apps/desktop/src/app/session/hooks/use-message-stream/duplicate-delivery-120104.test.tsx`、`duplicate-background-reply.test.tsx` | 双 socket/双发/后台回复重复 | 不重复气泡/不重复通知 |

- 另建议 M4 自建：
  - **双客户端并发审批**：A/B 同时回答同一 `prompt_id`；断言只有一个生效、另一端收到 `approval.settled` 清卡、无重复回答。
  - **长工具静默**：模拟 60s 无入站但有 working session；断言 probe 延迟不断开；真死时 2 次失败后重连。
  - **epoch 重启**：重连后 `replay_epoch` 变化；断言旧 cursor 清、live 帧保留、不拿旧 seq 误判。
  - **truncated + REST 重读**：replay 窗口截断；断言不画 tail、历史重读后完整。
  - **Ticket 过期**：缓存 wsUrl 重连必须失败并重新 mint；确认代码没有复用。
  - **本地化**：所有 target 的 zh-Hans 覆盖；占位符/plural；术语 lint；通知/Widget 独立 bundle。

## 5. M4 真机优先级（补 iOS 未知）

1. 握手/重连：看服务端 `gateway.log`/`gui.log` 是否出现 `client.hello`、`client.capabilities`、`session.events.since`；锁屏/切网/杀进程后是否重连并恢复；**不抓包**。
2. 审批/追问：推送/通知内操作；双端回答；超时；断线重连后卡是否还在。
3. 会话恢复：`inflight/queued` 是否重复/丢失；REST 与 live 是否重复；长会话分页。
4. 发送/Stop/队列：busy 下发送是否遵守 `busy_input_mode`；Stop 是否只停 turn；队列 hold/Resume。
5. 通知/Live Activity：APNs 类别、E2E 锁屏、Live Activity 内容/生命周期；不要用真实隐私内容。
6. 语音：语音消息 vs Live voice；STT provider/中文；锁屏/后台；TTS 播放。
7. 附件/分享：系统分享入口、大文件、HEIC、取消/失败重试。
8. 本地化：系统 zh-Hans；主 App/通知/Widget/Share/Siri/权限弹窗；服务端 `display.language=zh` 的审批/通知静态句。
9. Device Access：只有 FAQ 冲突解决后才做真机；别把 Desktop `device_bridge` 与手机权限混为一谈。
10. 版本兼容：旧/新 gateway 的 `-32601`/4000/4094/4090；`409 client_upgrade_required`。

## 6. 安全/隐私/性能硬约束

- **不要**在 iOS 客户端保存 provider API key（语音 client-direct、模型直连）；语音/模型请求走 host relay 或 Keychain 中的用户自有 key（若产品明确支持 BYOK），并单独评审。
- **不要**在日志打印 `Authorization`/ticket/token/cookie/API key/push token；ts 的 server requests 包含 `sudo`/`secret`/`vault.*`，M3 要遮罩输入、不进 LLM/日志（M1 已有）。
- **不要**把 `approval.respond`/`clarify.respond` 的 `prompt_id`/`execution_generation` 当成可选：stale 回答必须拒绝（`canonical-protocol.ts:630-646`）。
- **不要**缓存 ticket；每次重连重新 mint；`ticket` 不落日志。
- **不要**让推送预览带明文；E2E/无内容 fallback；Live Activity 只 counts/times/keyed ids；通知动作在锁定/未解密时不提供。
- **性能**：delta 不要每个 token 触发 SwiftUI 更新；用 coalescing（类似 Desktop 的 delta queue/`flushQueuedDeltas`）；长 transcript 分页（120 行初始、older 按需）；`session.resume` 避免全量 `messages` 时用 `omit_messages` + REST；避免在内存保留所有历史。
- **后台**：iOS 会挂起 socket；不要把“桌面常驻”假设套到手机。锁屏/后台时服务端继续 turn；回前台 probe/reconnect + catch-up；Live voice 后台行为按 iOS 音频会话能力单独验证。
- **多连接/多 profile**：所有 REST/RPC 显式带 `connectionId`/`profile`；`profile` 不是全局唯一（每个连接都有 `default`）；用复合 scope（`client.ts:1373-1435`；`sessions.ts:671-745`）。

## 7. 需要产品/协议方拍板的决策

1. iOS 是否走 `native_dial`/`hermes-gateway-v1` 子协议，还是普通 WS + ticket？需要移动端/网关确认；M3 应先兼容两者。
2. `reply_surface` 是否发 `surface:'mobile'`，还是沿用 `desktop`/不发？旧后端对未知 surface 会拒绝（`channel.ts:474-484`）；需服务端确认。
3. `session.create` 的 `source` 是否接受 `mobile`？#173266 说 canonical 拒绝；桌面固定 `gui`；需服务端定义。
4. 是否做通知内审批/追问/回复（iOS actionable notifications）？桌面已支持；iOS 公开 issue 仍请求；需产品确认范围与 E2E 解锁条件。
5. 是否做 `display.language` 与 iOS 系统语言分离设置？是否给 iOS 增加 `mobile` surface 的语言包？
6. 是否允许本地 provider key/model 直连（BYOK）？默认建议不允许，避免 key 落设备。
7. 是否支持 Device Access（Calendar/Health 等）——先解决 FAQ/tools 冲突与隐私评审。
8. 是否支持 SSH 入口、Siri/Shortcuts、Live Activity 多 agent 并发、iPad 多窗口——按产品优先级。

## 8. 完成定义（M3 交付验收）

- [ ] 能在新/旧 gateway 上连接、握手（含 `-32601` 回退）、心跳、重连、前台恢复；无重拨风暴。
- [ ] 一个 session 的 live 流式/工具/完成在断线重连后不重复、不丢失、不伪造；replay gap 可恢复。
- [ ] 发送幂等；Stop 只停 turn；后台/子 agent 不被误杀；队列 hold/Resume 正确。
- [ ] 审批/追问在断线、多端、超时、锁屏下状态正确；stale 回答被拒。
- [ ] 会话列表/搜索/新建/切换与 Desktop 行为一致；cron 不淹没 recents（客户端过滤/API 分片）。
- [ ] 管理面端点/scope 正确；语音走 host relay；附件 canonical/legacy 双路径。
- [ ] 主 App + 5 个 target 的 zh-Hans 资源完整；通知/推送/服务端静态文案有明确语言契约。
- [ ] 上述 12 个官方测试向量有对应自动化；真机 P0 清单有结论；无凭据/隐私泄漏。
