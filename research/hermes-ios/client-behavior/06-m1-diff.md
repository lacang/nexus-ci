# 06 · 与 M1 报告的差异 / 需修正项 / 待确认

- M1 文件：`../mobile-ux/01-feature-matrix.md`（下称 M1-01）、`../mobile-ux/05-open-questions.md`（M1-05）、`../mobile-ux/03-glossary-zh-hans.md`（M1-03）。
- 本文只列“源码/契约改变或细化 M1 结论”的条目；一致项不重复。
- 再次提醒：pin 仓库没有 iOS 源码；以下“桌面已实现/服务端已支持”不等于 iOS 已有。

## 1. 需要修正/细化 M1 的条目

| M1 条目 | M1 结论（摘要） | 源码/契约证据 | 修正后结论 | 动作 |
|---|---|---|---|---|
| M1-01 **B6 会话搜索** | 移动端无官方搜索 UI 证据；服务端有 FTS/`session_search` | 桌面有 `searchSessions` → `GET /api/sessions/search?q=`，按 profile 作用域（`apps/desktop/src/api/sessions.ts:657-669`）；会话列表 `GET /api/sessions`/`/api/profiles/sessions`/sidebar 批量（`:144-208`、`:370-432`） | **服务端搜索 API 明确存在，桌面已用**；移动端是否暴露搜索 UI 仍待真机（App Store 未提） | M1-01 B6 的“无”改为“服务端有、桌面有；移动端 UI 待验证”；真机测试 P0-05 保留 |
| M1-01 **G4 通知内审批** | App Store 文案 vs #172427/#174503 冲突 | 桌面 `approval-request.ts:73-93` 给 native notification 加 approve/reject action；`native-notifications.ts:538-580` 把 approve→`once`、reject→`deny` 并调 `answerApproval`；canonical `deliveredPrompts` 与 `approval.settled`（`client.ts:218-320`、`1345-1357`） | **服务端/Desktop 支持**；iOS 端是否实现仍是移动端缺口/待真机（#172427 仍 open） | M1-01 G4 的“冲突”改为“桌面已实现；iOS 待确认”；真机 P0-10/11 必测 |
| M1-01 **E9 Device Access** | FAQ 说未启用 vs Tools 说 16 工具；冲突 | `device_bridge*` 是 **Desktop 的“用户电脑执行”桥**（`client.ts:585-590`；`channel.ts` 的 `device.*`），不是手机的 Calendar/Health；`mobile_device` 工具来自 `hermes-mobile-app-connector` 插件（`plugin-catalog/hermes-mobile-app-connector.yaml:6`，`default: true`，版本 2.0.4） | 源码**不能**解决 FAQ 冲突；`device_bridge` 与 `mobile_device` 是两个东西，**不要混用**；移动端 Device Access 仍需真机看 FAQ 是否过期 | M1-01 E9 加注“Desktop device_bridge ≠ Mobile Device Access”；真机 P0-15/P1-03 保留 |
| M1-01 **G6 Live Activity** | App Store 说显示哪些 agents；Tools 说只 counts/times/keyed ids | catalog 的 connector 描述明确：Live Activity snapshots 只带 **counts, times, HMAC-keyed ids, never names or text**；含 push relay/APNs/FCM（`plugin-catalog/hermes-mobile-app-connector.yaml:6`）；无 ActivityKit 源码（无 iOS） | 隐私契约**支持“只带计数/时间/keyed id”**；App Store 的“which agents”可能是头像/keyed id 视觉，不是文字名；仍待真机 | M1-01 G6 保留“待验证”，补充“desktop/connector 只保证 counts/times/keyed ids” |
| M1-01 **G9 本地化** | 仅 English；无移动 i18n；M1-03 给术语 | `LocaleSurface = core\|tui\|desktop`，无 mobile（`gateway-contract.generated.ts:2200`）；Web 17 语言、Desktop 9 内置 + backend/plugin pack（`web/src/i18n/context.tsx:5-40`；`apps/desktop/src/i18n/catalog.ts:1-28`；`registry.ts:1-180`） | **官方桌面/Web 有成熟 i18n，但移动端没有 surface/源码**；iOS 必须自带 String Catalog；不能直接复用 desktop pack | M1-03 补充“Approve=批准”“提供方 vs 服务商”差异；M3 按 04 执行 |
| M1-01 **A6 SSH** | 部分：App Store 称可 SSH；文档有客户端契约；Android 有请求 | shared 有 SSH 客户端契约相关模块（`apps/shared/src/ssh-gateway-attach-errors.ts`、`apps/shared/src/node/gateway-client.ts` 等）；但仓库无 iOS 实现 | 服务端/协议契约存在；**iOS 是否有 SSH 入口仍无源码证据**，保持“部分/待真机” | 不改结论；真机 P0-02/P0-04 记录 |
| M1-01 **D2 审批 / #174503** | smart approval 推送未到手机、命令超时 | canonical `approval.request` 事件 + `approval.respond`/`approval.settled`；Desktop 还维护 `approval.pending`/`approval.received`（`store/prompts.ts:553-660`）；`request.cancel reason=timeout` 有明确系统行（`input-requests.ts:244-270`） | 服务端审批队列/超时/多端收敛是完整的；iOS 的“推送未到/无法回答”是**移动端适配/推送接线问题**，不是协议缺失 | M1-05 Q0-2/Q0-3 保留为移动端真机项；M3 可按 desktop 逻辑实现 |
| M1-01 **B7 跨端同步** | 有；共享 gateway session；公开 issue 有缺失 | gateway 是 session 权威；`session.resume` 返回 `inflight/queued/open_requests`；Desktop 与 mobile 共享同一 session（`use-session-actions`、`gateway-events`） | 一致；补充：客户端有乐观行/journal/retained mutation，**不是纯服务端事实源**；同步问题常是客户端 dedupe/排序/重放，不是服务端没存 | M1-02 的“服务端唯一事实源”改为“已结算状态以服务端为准；未结算由客户端幂等维护” |
| M1-01 **C5 工具调用真实过程** | 部分：公开 issue 有 tool/thinking 隐藏、黑屏；iOS 待验证 | Desktop 完整实现 `tool.generating/start/progress/complete`、`tool_id` 归并、`isRedeliveredToolEvent`、`tool.progress` 只做 annotation；`tool.complete` 清 progress（`tools.ts`、`tool-parts.ts`） | 桌面行为可作为“真实过程”的参考实现；iOS 是否展示参数/结果/耗时仍待真机；不要把 Desktop 的 `tool.generating` 建成空行 | M1-01 C5 补充参考行为；M3 按 02 §6 |
| M1-01 **D5 steer/queue** | 部分；#173623 iOS 不遵守 busy_input_mode、#174645 长会话只能 queue | `session.steer/redirect` 返回 redirected/queued；`busy_input_mode` 读失败回落 queue；`prompt.steer_queued/replace_queued/resume_queue/cancel`（`use-prompt-actions/index.ts:961-1116`；`discard-lost-prompt.ts`；`use-busy-input-mode.ts:47-108`） | 桌面语义完整；iOS 的 busy 行为仍待真机；M3 应照抄“读配置→失败回落 queue→不丢字” | 保留 M1-05 Q1-x；M3 加 busy 模式测试 |
| M1-01 **G1/G2 通知** | 有；公开 issue 分类/开关不可靠 | Desktop native kinds 与 `shouldFire` 规则（`native-notifications.ts:26-46`、`:192-220`）；mobile 类别是另一套（M1 `[M]`）；connector 支持 APNs/FCM + E2E 预览 + Live Activity（`plugin-catalog/...:6`） | 两套 taxonomy 需要映射；不要假设 Desktop 的 `kind` 字符串等于 mobile 类别；推送分类/开关 bug 可能在 relay/connector 端 | M3 建映射表；M4 每类单独测 |
| M1-05 **Q0-15 版本偏斜** | 旧 App 可能 409；iOS 1.0 vs server 1.1.0 | 客户端有大量 legacy 兼容：`-32601` 回退、`LEGACY_STRIP`、`DROPPABLE_CREATE_FIELDS`、`isMissingRpcMethod`、`admitted` 等（`client.ts:111-135`；`session-create-request.ts:26-145`） | 服务端/桌面有版本协商和字段回退；**mobile 1.0 是否实现这些兼容未知**；M3 必须按“新/旧后端都要能连”设计 | 保留 M1-05 Q0-15；M3 加协议兼容测试 |
| M1-03 **术语** | 审批=审批；Allow once/Always allow/Deny；provider=服务商；agent=智能体 | 官方 Desktop zh 同时用 批准/审批、提供方/服务商、代理/智能体、子代理/子智能体（`zh.ts:364-366`、`:637`、`:3878-3888`；`zh_approval.ts:4-12`） | **M1-03 需要增加“Approve=批准（动作）/Approval=审批（流程）”**，并统一 provider/agent；不能直接搬桌面 zh | 见 04 §5；M3 先冻结 |

## 2. 与 M1 不冲突但需要补的“新事实”

1. **Web 的 Chat 是 PTY，不是 JSON-RPC**：`web/src/pages/ChatPage.tsx:1-21` 明确 `hermes --tui` inside xterm；ChatSidebar 才是 `/api/ws` sidecar + `/api/events`。M1 把“Webapp”作为官方参考时，M3 **不能**把 Web 的终端交互/重连逻辑套到 iOS 聊天。
2. **`client.hello` 折叠握手**：M1 的服务端视角没有 client 侧首帧/水位；这是 M2 新事实，M3 必须实现或至少能回退。
3. **`session.events.since` 重放 + seq 水位**：M1 只提到 session 共享/同步；客户端有明确的 per-session seq/epoch/重放 hold/`snapshot_required`。
4. **乐观消息 `submission_id` + journal**：M1 只列“防重复消息”原则；客户端实现是 UUID + journal + `user_row_id` + `admitted` 校验，比简单“重试同 id”更细。
5. **`session.interrupt` 的 turn-only 语义**：M1 把“停止”列为能力；M2 补充 Stop 不杀后台进程/子 agent、`hold_queue`、`prompt.resume_queue`、`prompt.cancel` 的区别。
6. **`approval.pending`/`approval.received`/`approval.settled`**：M1 只提到审批推送/卡片；客户端有 queue id、server request id、pending 重放、跨端 settled、330s 超时/重试。
7. **`prompt.submit` 30 分钟 ack 超时**：不是短 RPC；M3 不能用 30s 判断发送失败。
8. **本地桌面 `client.capabilities {desktop_local:true}`**：Desktop 特有；不要误认为 mobile 必须发。
9. **`client.kind=mobile` 是已知身份**：但没有任何移动端实现/能力声明；别把 `kind` 当功能 gate。
10. **`hermes-mobile-app-connector` 2.0.4** 仍有 `mobile_device` 16 工具与 push/Live Activity；`hermes-mobile-voice` 是**社区**插件（`plugin-catalog/hermes-mobile-voice.yaml:1-16`），不是官方客户端；`hermes-mobile` 是**社区**适配器（`geniok1980/hermes-mobile-adapter`，`plugin-catalog/hermes-mobile.yaml:1`），不能当官方证据。

## 3. 待真机 / 待源码确认清单

### P0（影响 M3 架构）
1. **移动端用哪条传输/认证**：`native_dial` + 子协议（`hermes-gateway-v1`/ticket）还是普通 WS + query `ticket`/`token`？是否支持 `resumed_handshake` / `client.hello`？ticket endpoint 是 `/api/auth/ws-ticket`、`/api/webapp/socket-ticket` 还是别的？  
   → 真机抓**服务端日志的握手方法名/状态**即可，不要抓包；看 `gateway.log`/`gui.log` 是否出现 `client.hello`/`client.capabilities`/`session.events.since`。
2. **移动端 `client.capabilities` 是否声明 `server_requests`**，以及是否能处理 canonical `approval.request`/`clarify.request` 事件和 `approval.respond`/`clarify.respond`？#172427 仍 open，App Store 文案称可批准。
3. **移动端是否调用 `session.activate`/`session.resume` 返回的 `open_requests`/`pending_approval`**，重连后是否恢复审批/追问卡？
4. **移动端 `source=mobile` 的 `session.create`**：#173266 说 canonical 拒绝；桌面 canonical 当前固定 `source:'gui'`（`canonical-protocol.ts:613-627`）。M3 要确认服务端是否接受 `source=mobile`；否则用 `source` 允许值（或 `client` 身份）。
5. **iOS 语言资源到底有没有**：App Store `languageCodesISO2A=['EN']`、#148341 说无 i18n、#175420 请求源码；真机看 Settings 是否有 Language、系统切 zh-Hans 后主 App/通知/Widget/Siri/权限弹窗语言。`LocaleSurface` 无 mobile 说明服务端 pack 不会覆盖 iOS 主 UI。
6. **通知内操作**：iOS 是否真的能在锁屏/解锁通知上 Approve/Reply？#172427/#174503；桌面已实现，iOS 待确认。
7. **APNs/E2E/Live Activity**：锁屏是否无正文/无操作；Live Activity 显示什么（名字/头像/计数/keyed id）；是否与 `hermes-mobile-app-connector` 的 counts/times/keyed ids 契约一致。
8. **Device Access 是否启用**：FAQ vs tools/plugin catalog；真机看 Settings 是否有 Device Access、能否授权、16 工具是否可用。不要把 Desktop `device_bridge` 当手机权限。
9. **语音**：语音消息是否自动转写；`stt.provider` 是否被使用；中文听写标点；Live voice 在锁屏/后台；`hermes-mobile-voice` 社区插件描述（app 1.0.0–1.0.6 语音消息带自动转写失败标记）是否仍成立。
10. **SSH**：iOS 是否有 SSH 入口；Android 请求 #175329 暗示 iOS 可能已有；仓库无实现。

### P1
11. **会话搜索 UI**：服务端 REST 存在（`/api/sessions/search`），iOS 是否有搜索入口/范围/结果跳转？
12. **多实例/多连接**：`connectionId`/profile scope 在 iOS 是否可见；第二 server agents 丢失（#171838）；实例标签（#172707）；首页连接状态（#175740）。
13. **queue hold/Stop**：iOS Stop 是否也 `hold_queue`；是否有 Resume queue；`/stop` vs Stop 是否一致。
14. **版本兼容**：iOS 1.0 是否处理 `-32601`、`4000/4094`、`4090 SESSION_OWNER_BUSY`、`409 client_upgrade_required`；服务端 v1.1.0 与 App 1.0 的兼容。
15. **i18n 字符串来源**：审批/通知/错误哪些是 App 本地、哪些是服务端/推送；是否有 `message_key`/`args`；`display.language` 是否影响服务端推送。
16. **共享/复制/附件**：iOS 分享扩展入口（#172193）、`file.attach`/`image.attach_bytes` 走 WS 还是 REST、是否能在 iOS 上传大文件。
17. **多端审批并发**：两个客户端同时点批准/拒绝，服务端 first-wins/`resolved:0`；iOS 是否收到 `approval.settled` 并清卡。
18. **Web PTY 与 iOS 的差异**：不要把 Web ChatPage 的 `pty` 行为当 mobile；需要单独验收。

## 4. 对 M1 文件的具体小改建议（不在本次写回）

- `01-feature-matrix.md` B6：加“桌面 `searchSessions`/`/api/sessions/search` 存在；移动端 UI 待验证”。
- `01-feature-matrix.md` E9：加“`device_bridge`（Desktop 用户电脑）≠ `mobile_device`（手机 Device Access）”。
- `01-feature-matrix.md` G4：加“Desktop native notification action 已实现；iOS 待确认”。
- `01-feature-matrix.md` G6：加“connector 契约只保证 counts/times/HMAC-keyed ids；‘which agents’为产品文案，不等于文字名”。
- `05-open-questions.md` Q0-15：加“桌面已有 `-32601`/字段回退；iOS 是否实现待确认”。
- `03-glossary-zh-hans.md`：增加 `Approve=批准（动作）`；`Approval=审批（流程/模式）`；`Allow=允许`；`Deny/Reject=拒绝`；并标注 provider/agent 在 Desktop 现状不一致。
