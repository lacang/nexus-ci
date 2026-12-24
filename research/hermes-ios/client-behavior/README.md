# M2 官方开源客户端行为规范提取

- 任务：`tsk_7789d425a0`；承接 `tsk_f5aeb24acb`（M1）。
- 固定 pin：`/opt/data/nexus-hermeskit-research/upstream/hermes-agent` @ `50deabc2083cf16e103438ed4bfc3db58cfff0fc`（2026-12-24T12:05:31-06:00），工作区干净。
- 只读研究：未改仓库、未碰生产、未运行生产服务。该 checkout 采用 sparse checkout（`approval, apps/docs, apps/shared, docs, gateway, hermes_cli, hermes_platform, hermes_sdk, plugin-catalog, plugins`）；`apps/desktop` 与 `web` 虽被 git 跟踪但未物化。本次通过 `git archive HEAD <paths>` 把这些路径只读到 `/tmp/nhk-client-src`（不写入仓库），引用行号均对应上述 pin。
- 重要范围事实：**仓库里没有 iOS/Android 客户端源码**（`git ls-tree -d HEAD apps` 只有 bootstrap-installer/desktop/docs/shared；搜索无 `apps/ios`/`apps/mobile`；公开 Issue #175420 仍请求开源移动端）。因此 M2 的“官方开源客户端”实际是 **apps/shared + apps/desktop（Electron）+ web（浏览器 Webapp）**；iOS 行为只能从这些客户端/服务端契约推演，并标记“待移动端确认”。
- 证据规则：所有关键结论带 `path:line`；`apps/desktop`/`web` 路径按仓库根相对路径写（不是 `/tmp`）。测试文件也作为行为规格引用，但会标明是 test。

## 一、结论先行

1. **协议核心是共享的 JSON-RPC 客户端，不是 Web 的 PTY**：`apps/shared/src/json-rpc-gateway.ts` + `json-rpc-channel.ts` 被 Desktop、Web 侧栏和 TUI 复用；包含握手、心跳、请求超时、server→client 请求、重连重放、seq 水位。**Web 的 ChatPage 是 xterm.js + `/api/pty` 的终端嵌入**（`web/src/pages/ChatPage.tsx:1-21`），ChatSidebar 只是 `/api/ws` sidecar + `/api/events` 订阅；**M3 不应照抄 Web 聊天实现**，应照抄 shared/desktop 的 canonical JSON-RPC 语义。
2. **握手**：`gateway.ready` 先到。它带 `resumed_handshake`、`heartbeat`、`replay_epoch`、`session_authority`、`reply_surface`。若 `resumed_handshake=true`，客户端首帧发 `client.hello`（能力 + 每会话 watermark/epoch + 折叠重放），一次往返拿到 `capabilities_result`、`per_session_replay`、`open_requests`；若后端不认（`-32601`）或超时，**在同一条 socket 上**退回 `client.capabilities {server_requests:true}` + 每会话 `session.events.since`，**绝不重拨**。没有 `resumed_handshake` 则直接 legacy 序列。`gateway.ready.session_authority=true` 时进入 canonical 线（`session.resume`/`session.activate`、`approval.request`/`clarify.request` 事件、`prompt_id` + `execution_generation`）；否则 legacy 线（服务端请求 `approval`/`clarify`、`open_requests` 重投）。两条线都要支持，按 ready 能力探测切换。
3. **连接健壮性细节必须照抄**：心跳 `gateway.ping` 15s 间隔 / 45s deadline（仅当 `gateway.ready.heartbeat=true` 才启动），桌面/Web 用 `any-inbound`（任何入站帧都算活）；5s liveness probe；有会话在跑时第一次超时先延迟（3s 后再探），连续 2 次失败才断；空闲时第一次失败就断；`-32601` 视为活着。重连：base 300ms / cap 15s 全抖动指数退避，连接稳定 5s 才重置阶梯；connect 超时 15s；请求默认 120s、`prompt.submit` 1800s、`approval.respond` 330s。唤醒/焦点/visibility/online/power-resume 会触发探测或重连，forced wake 15s 合并。
4. **重放不是“重拉消息”，是 seq 水位 + epoch + 折叠**：每个 session 维护 `lastSeenSeq`，`dispatchIfNewer` 丢弃 `seq <= prev`；重连时先挂起该会话 live 帧（`replayHold`），`session.events.since` 或 `client.hello` 返回后再按 seq 合并；`snapshot_required` 会清 cursor 并发 `session.replay_gap`，消费者用 `session.resume({authoritativeSnapshot:true})` 重新取权威快照；`truncated` 跳过整窗并把水位推到 head；后端重启/epoch 变化清掉旧编号的 cursor。客户端最多保留 256 个会话游标，淘汰时发 `replay_gap`，不静默丢。
5. **重连后的会话恢复有明确合并规则**：`session.resume` / `session.activate` 返回 `messages`、`inflight`、`queued`、`pending_approval`、`open_requests`、`pending_connection`、`todo_state`、`info`。`open_requests` 由共享 channel 在返回结果前重投给 handler；`inflight`/`queued` 以稳定 id 拼到已持久化的 transcript 尾部，**不得把已落库的 inflight.user 再画一遍**；`inflight.corrections` 按 `correction_offsets` 插到已流式输出之间；REST 持久化 transcript 是展示权威，但实时流可能更新；replay 与 history 竞态时先等 replay barrier。
6. **客户端不是纯被动**：乐观消息、`submission_id` 幂等、`user_row_id` 绑定、prepared submission journal、retained mutation request_id、`session.events.since` cursor、pending Stop 重发、`deliveredPrompts` dedupe 都是客户端状态。M1 的“服务端是唯一事实源”应理解为“**已结算状态以服务端为准**”；未结算的发送/审批回答需要客户端持久化和幂等重试，否则会丢/重。
7. **审批/追问**：legacy 用 server→client JSON-RPC request（`approval`/`clarify`/`sudo`/`secret`…），canonical 用 `approval.request`/`clarify.request` 事件 + `prompt_id` + `execution_generation`，回答分别走响应帧或 `approval.respond`/`clarify.respond`/`clarify.lock`。审批按 session 排队，默认等 300s；桌面把 `approval.respond` 超时设为 330s 并允许一次幂等重试。**桌面原生通知确实带 Approve/Reject action 并可从通知回答**（`approval-request.ts:73-93`、`native-notifications.ts:538-580`）——所以 M1 的“通知内审批冲突”应细化为“**服务端/桌面支持；iOS 端公开反馈缺失**”。canonical 的 `approval.settled`/`clarify.settled` 在任一 viewer 回答后关闭其他端的卡。
8. **Stop 的语义**：`session.interrupt` 只停当前 turn；**后台进程/子 agent 继续跑**（`stop-turn.ts:14-23`）。桌面 Stop 会 `hold_queue:true` 暂停队列，直到 `prompt.resume_queue`；`/stop` slash 不 park 队列也不清理 background。失败会回滚乐观 stopped 状态并只对“同一轮”提供 Retry；`execution_generation` 把 Stop 绑定到点击时的 run，重连后不会误杀新 run。
9. **排队/引导/重定向**：`prompt.submit` 带 `submission_id`、`queued`、`interrupt_admission_id`；`session.redirect` 是“打断当前生成、重建 live turn”，`session.steer` 是在下一次工具结果处注入（不写 transcript 的 hidden 版本）；返回 `redirected` 或 `queued`；busy 时还有 `prompt.steer_queued`/`replace_queued`/`resume_queue`/`cancel`。`display.busy_input_mode` 读取失败时回落 `queue`（不丢字）。
10. **本地化资源成熟但不可直接用于 iOS**：Web 17 语言、Desktop 9 内置 + 后端/插件语言包；desktop 有 `i18n.languages`/`i18n.catalog(surface:'desktop')` 的运行时 pack；locale id 是 `zh`/`zh-hant`（`zh-Hans` 只作 alias）。**`LocaleSurface` 只有 `core|tui|desktop`，没有 `mobile`**；App Store 仍 English-only；#148341/#175420 说明移动端没有 i18n/源码。iOS 必须自己做 String Catalog；可把 desktop/web 的 zh 当翻译记忆，但现有官方 zh 术语不一致（“代理”vs“智能体”，“批准”vs“审批”，“提供方”vs“服务商”），需要先统一（见 `04-localization.md`）。
11. **M1 中若干“无证据”应更新**：会话搜索在桌面端是 `searchSessions` → `GET /api/sessions/search?q=`（`api/sessions.ts:657-669`），不是不存在；只是移动端 UI 未公开。Device Access 的 FAQ 冲突不能用本仓库的 `device_bridge` 解决——后者是 Desktop 的“用户电脑”执行桥，不是手机 Calendar/Health。App Store 的“从通知批准”在桌面有实现，但 iOS 端仍待确认。完整对照见 `06-m1-diff.md`。
12. **最大风险**：iOS 端没有源码，所有“照抄”都要在 Swift/WebSocket 上重写并用官方测试向量验证；iOS 后台会挂起 socket/语音，不能照搬桌面“窗口常驻”假设；ticket 是一次性 30s TTL，不能缓存；语音的 client-direct 路径会把 provider key 放客户端（`voice-client-direct.ts:1-16`），**M3 不要照抄到 iOS**，走 host relay。

## 二、交付文件清单

| 文件 | 内容 |
|---|---|
| `README.md` | 结论、范围、证据、交付清单 |
| `01-connection-lifecycle.md` | WS 子协议/鉴权/ticket；`gateway.ready`、`client.hello`、`-32601` 回退；心跳/liveness/超时/退避/状态机；前后台处理 |
| `02-event-processing.md` | 信封/按 session 分发；seq 去重/水位；`session.events.since`/折叠重放；`snapshot_required`/`replay_gap`；`session.resume` inflight/open_requests 合并；乐观消息；delta 段边界；工具状态归并 |
| `03-interaction-control.md` | 发送/停止/steer/redirect/queue/resume_queue；审批/追问状态、超时、多端回答；会话列表/切换/新建/搜索；模型/技能/MCP/插件/定时/语音/附件路径；错误与通知 |
| `04-localization.md` | Web/Desktop 语言资源结构、key 组织、语言包机制、locale 映射；与 M1 `03-glossary-zh-hans.md` 对照；iOS String Catalog 方案 |
| `05-state-machines-and-sequences.md` | 状态机、Mermaid 序列图、关键帧示例、时序常量表 |
| `06-m1-diff.md` | 与 M1 功能矩阵/待验证清单不一致或需修正的条目 |
| `07-m3-m4-recommendations.md` | 给 M3（实现）与 M4（验证）的直接建议：照抄/适配/不要照抄、验收测试向量、风险 |
| `sources.md` | pin、提取方法、关键源文件与行号索引、未读范围 |

## 三、M3/M4 一句话建议

- **M3 必须照抄的“协议语义”**（不是代码）：`gateway.ready` 能力探测、`client.hello` 折叠 + `-32601` 同 socket 回退、`client.capabilities` 声明、`gateway.ping` 心跳与有工作时的延迟探测、per-session seq/epoch replay、`session.resume` 的 `inflight`/`queued`/`open_requests` 合并、`submission_id` 幂等+journal、`turn_id/segment/offset` delta 去重、tool 事件按 `tool_id` 归并、`approval`/`clarify` 的 `prompt_id`+`execution_generation` 门禁、Stop 的 turn-only 语义与队列 hold、`approval.settled`/`clarify.settled` 多端收敛。
- **M3 必须适配**：iOS `URLSessionWebSocketTask`/后台挂起、APNs/E2E 推送、Live Activity、Face ID、STT/TTS（走 host relay，不在设备放 provider key）、ticket 每次重连现取、`URLSession` 与文件上传策略。
- **M3 不要照抄**：Web 的 xterm/PTY 聊天（`web/src/pages/ChatPage.tsx`）、Web 的 `localStorage` locale、`/api/events` 订阅 socket 的 15 次重试配置（它只服务侧栏）、Electron 的 `desktop_local`/`userDevice`/`device_bridge`/`window.read`/`preview.act`、桌面 `voice-client-direct` 的 provider key 直连、任何把服务端 `display.language` 当移动端 UI 语言的做法。
- **M4 的验收**：优先把官方 shared/desktop 的测试向量移植为 conformance tests（`json-rpc-gateway-handshake.test.ts`、`json-rpc-gateway-replay.test.ts`、`json-rpc-channel.test.ts`、`segment-identity-replay.test.tsx`、`replay-gap.test.tsx`、`interim-redelivery.test.tsx`、`duplicate-completion.test.tsx`、`optimistic-user-dedup.test.ts`、`restore-pending-approval/clarify.test.ts`），再用真机补 APNs/Live Activity/麦克风/中文输入/分享扩展/Device Access。不要用 Web PTY 行为做移动端验收基线。

## 四、未解/风险（摘要）

- **没有 iOS 源码**：`client.kind` 支持 `mobile`，但移动端实际走 `native_dial` 还是 legacy、用 ticket 还是 `hmb_` token、是否支持 `client.hello`，都需要真机/抓包（**不要抓包原文**，看 `gateway.log`/握手日志即可）确认。详细见 `06-m1-diff.md`。
- **`client.hello` 折叠与 `-32601` 回退**只在 shared 单测验证，移动端需要自己复现；后台挂起后静默 45s 可能被系统延迟，回前台必须主动 probe/reconnect。
- **官方 zh 术语不统一**：M3 若直接搬运桌面 zh 会带入“代理/智能体”“批准/审批”“提供方/服务商”混用；建议先按 `04-localization.md` 的差异表冻结。
- **`hermes-mobile-voice` 是社区插件**（`plugin-catalog/hermes-mobile-voice.yaml:1-16`），不是官方客户端；它描述 app 1.0.0–1.0.6 语音消息以音频附件 + “自动转写失败”标记到达，暗示移动端语音转写/STT 仍不稳定。不要把它当官方承诺。
- **`hermes-mobile-app-connector` 当前 catalog 版本 2.0.4**（`plugin-catalog/hermes-mobile-app-connector.yaml:9-12`），与 M1 引用的 2.0.3 公开 issue 不同；以真机/实际安装为准。
- **M1 的“通知内审批”**：桌面有，iOS 公开反馈缺；M3 可直接按 canonical prompt 事件 + `approval.respond` 实现，不需要等服务端。
