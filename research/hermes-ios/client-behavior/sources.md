# 来源、pin 与证据索引

## 1. Pin 与读取方法

- 仓库：`/opt/data/nexus-hermeskit-research/upstream/hermes-agent`
- Pin：`50deabc2083cf16e103438ed4bfc3db58cfff0fc`（`git log -1`：2026-12-24T12:05:31-06:00，`test(e2e): look up models before opening the live-listener connection`），工作区干净。
- Sparse checkout 顶层：`approval`, `apps/docs`, `apps/shared`, `docs`, `gateway`, `hermes_cli`, `hermes_platform`, `hermes_sdk`, `plugin-catalog`, `plugins`。
- `apps/desktop` 与 `web` 被 git 跟踪但**未物化**；本次用只读 `git archive HEAD <paths> | tar -x -C /tmp/nhk-client-src` 读取（未改仓库、未改工作区、未写入仓库）。所有 `apps/desktop/...`、`web/...` 的行号均对应上述 pin 的 git 对象内容。
- 仓库 **没有** `apps/ios`/`apps/android`/`apps/mobile`；`git ls-tree -d HEAD apps` 只有 `bootstrap-installer`、`desktop`、`docs`、`shared`。公开 Issue #175420“Hermes Mobile source code”仍 open（M1 已引）。因此没有 iOS 源码可读；移动端行为只能从 shared/desktop/web/契约/插件 catalog 推导，并标“待移动端确认”。
- 未运行测试、未启动服务、未修改生产；未输出凭据/用户数据。

## 2. 关键源文件（按主题）

### 2.1 连接/握手/心跳/重连
| 文件 | 重点行 | 内容 |
|---|---|---|
| `apps/shared/src/json-rpc-gateway.ts` | `:19`；`:72-90`；`:219-265`；`:321-371`；`:422-596`；`:697-736`；`:805-837`；`:899-949`；`:951-1011`；`:1018-1105`；`:1107-1181`；`:1183-1261`；`:1278-1294` | state、超时、hello/重放/epoch、connect、handleEvent、replay hold、helloParams、applyWindow、fetch/since、snapshot_required、truncated、adoptEpoch、flush |
| `apps/shared/src/json-rpc-channel.ts` | `:106-113`；`:207-220`；`:243-255`；`:486-564`；`:590-667`；`:669-682`；`:740-785`；`:795-829`；`:839-873`；`:925-938`；`:946-1043`；`:1059-1155` | 错误码、hello、心跳常量、请求 timeout/abort、server request 分发、open_requests、handshake、-32601 回退、capabilities、client announce、心跳/stall probe |
| `apps/shared/src/gateway-liveness-policy.ts` | `:44-66`；`:99-109` | probe 5s、失败 2 次、3s 重探、决策 |
| `apps/shared/src/reconnect-backoff.ts` | `:27-58` | 300ms/15s 全抖动、稳定 5s |
| `apps/shared/src/websocket-url.ts` | `:9-15`；`:39-109`；`:161-177` | 每次 mint ticket、reauth、wss URL |
| `apps/shared/src/gateway-events.ts` | `:19-83` | 事件信封、client-local 事件、canonical prompt event |
| `apps/desktop/src/api/canonical-protocol.ts` | `:1-22`；`:44-55`；`:380-391`；`:592-646`；`:680-744`；`:877-895` | canonical wire、子协议/ticket、prompt 参数、prompt 响应校验、snapshot 投影 |
| `apps/desktop/src/api/dial-readiness.ts` | `:11-13`；`:61-108`；`:125-165` | public dial ready 等待、15s、canonical 选中、open 按住 |
| `apps/desktop/src/api/client.ts` | `:50-67`；`:71-104`；`:208-320`；`:394-423`；`:489-518`；`:620-675`；`:795-968`；`:1000-1145`；`:1290-1362` | 超时、canonical prompt、attach/路由、connect、request/readiness、Stop/canonical redirect、session_authority/ready listener |
| `apps/desktop/src/app/gateway/hooks/use-gateway-boot.ts` | `:163`；`:177`；`:502-760`；`:1262-1304`；`:1340-1375`；`:1527-1542`；`:1544-1596`；`:1599-1640` | 重连/退避、唤醒、前后台/online、backend exit、稳定 open |
| `apps/desktop/src/app/gateway/hooks/wake-recovery.ts` | `:174-371`；`:427-466` | probe/defer/reprobe、attempt/route token |
| `apps/desktop/src/store/gateway.ts` | `:700-713`；`:831-863` | secondary 退避/ready/state |
| `web/src/lib/gatewayClient.ts` | `:31-66` | Web 侧栏 JSON-RPC client（继承 shared） |
| `web/src/pages/ChatPage.tsx` | `:1-21`；`:1120-1283` | Web Chat = xterm PTY（`/api/pty`），不是 JSON-RPC；PTY 重连/keepalive |
| `web/src/components/ChatSidebar.tsx` | `:1-30`；`:78`；`:350-376` | 双 WS 架构（/api/ws sidecar + /api/events）；sidecar 5 次重连 |
| `web/src/lib/eventsFeedClient.ts` | `:23-76` | `/api/events` 订阅（replay off、heartbeat off、15s） |
| `web/src/lib/events-reconnect.ts` | `:11-50` | 1s–30s 确定退避、15 次、1000/4401/4403 |
| `web/src/lib/api.ts` | `:290-320` | `/api/auth/ws-ticket`、30s、单次 ticket |

### 2.2 事件/重放/恢复/合并
| 文件 | 重点行 | 内容 |
|---|---|---|
| `apps/desktop/src/lib/gateway-events.ts` | `:26-51`；`:67-69`；`:97-125`；`:139-159`；`:168-242` | unscoped 类型、subagent 必须带 id、审批重放、pin/多流歧义、session 路由 |
| `apps/desktop/src/app/session/hooks/use-message-stream/gateway-event/index.ts` | `:48-104`；`:115-149`；`:206-327` | handler 顺序、execution fence、路由、straggler、draft/provider wait、finally note |
| `.../gateway-event/lifecycle.ts` | `:338-383` | replay_gap → 权威 resume |
| `.../gateway-event/message-stream.ts` | `:143-439`；`:442-717` | message.start/去重/queue、delta/interim/reasoning、message.complete 清理 |
| `.../use-message-stream/segment-identity.ts` | `:1-81` | turn_id/segment/offset、admitSegmentDelta、admitSegmentSeal |
| `.../use-message-stream/collapse-duplicate-final.ts` | `:9-148` | final 与 interim/工具前 interim 折叠 |
| `.../use-message-stream/index.ts` | `:651-784`；`:786-864`；`:866-1170` | delta 队列、tool upsert/dedupe、interim limit、completeAssistantMessage |
| `.../use-message-stream/gateway-event/tools.ts` | `:74-102`；`:119-125`；`:143-177`；`:180-297` | tool.progress、retire、subagent、tool start/complete |
| `apps/desktop/src/lib/chat-messages/tool-parts.ts` | `:347-406`；`:422-505`；`:533-554`；`:587-652` | upsertToolPart、owner、重投检测 |
| `apps/desktop/src/app/session/hooks/use-session-actions/utils.ts` | `:864-1158` | inflight/queued 合并、corrections、fold partial |
| `.../use-session-actions/optimistic-user-dedup.ts` | `:186-253`；`:290-382` | 乐观行匹配/去重、inflight persisted |
| `.../use-session-actions/resume-reconcile.ts` | `:28-93` | resume snapshot 与 live transcript 竞态 |
| `.../use-session-actions/restore-pending-approval.ts` | `:7-33` | pending approval 恢复 |
| `.../use-session-actions/restore-pending-clarify.ts` | `:11-53` | pending clarify 与 open_requests |
| `.../gateway-event/status.ts` | `:64-127`；`:129-160`；`:386-495` | error toast/disk full、frame id、notification.show/clear、error surface |
| `apps/shared/src/gateway-contract.generated.ts` | `:3705-3780`；`:4228-4245`；`:5805-5940`；`:6000-6075`；`:6124-6155`；`:6650-6675`；`:7200-7300` | resume/events/snapshot/submit/hello/ready/方法表 |

### 2.3 交互/审批/会话/管理
| 文件 | 重点行 | 内容 |
|---|---|---|
| `apps/desktop/src/app/session/hooks/use-prompt-actions/submit.ts` | `:480-538`；`:1423-1500`；`:1579-1699` | delivery route、submit 参数、busy 重试、receipt |
| `.../use-prompt-actions/queue-if-busy.ts` | `:25-63` | kickoff 排队 |
| `.../use-prompt-actions/stop-turn.ts` | `:14-37`；`:56-147`；`:149-200` | Stop turn-only、乐观/回滚、Retry、hold_queue |
| `.../use-prompt-actions/index.ts` | `:120-299`；`:857-930`；`:935-1165` | 附件上传、Stop、redirect/steer、hidden prompt |
| `.../use-prompt-actions/rewind.ts` | `:382-...` | image.attach_bytes 等（辅助） |
| `.../use-busy-input-mode.ts` | `:18-108` | busy 模式读取/失败回落 queue |
| `apps/desktop/src/store/prompts.ts` | `:443-745` | 审批队列、receive、replay pending、answerApproval、330s |
| `apps/desktop/src/store/clarify.ts` | `:12-27`；`:110-135`；`:226-335`；`:337-418` | clarify 结构、per-session、skip、lock 串行 |
| `.../gateway-event/server-requests.ts` | `:122-138`；`:297-386`；`:925-1031` | window-owned、notify/park、handler 分发 |
| `.../gateway-event/approval-request.ts` | `:23-137` | 审批卡字段、native actions |
| `.../gateway-event/input-requests.ts` | `:66-105`；`:135-308` | settled、request.cancel/timeout/凭据卡 |
| `apps/desktop/src/store/native-notifications.ts` | `:26-46`；`:156-220`；`:374-410`；`:538-580` | native kinds、去重、shouldFire、approval action |
| `apps/desktop/src/store/notifications.ts` | `:20-75`；`:512-640` | toast kind/duration、notify/notifyError |
| `apps/desktop/src/app/session/hooks/use-session-actions/index.ts` | `:680-800`；`:1300-1559`；`:1800-1970` | 新建、暖 activate、冷 resume |
| `apps/desktop/src/app/session/hooks/use-session-actions/session-create-request.ts` | `:26-145`；`:178-239` | create 字段/旧后端回退 |
| `apps/desktop/src/api/sessions.ts` | `:144-208`；`:370-432`；`:657-669`；`:692-785` | list/all profiles/sidebar/search/messages/paging |
| `apps/desktop/src/api/models.ts` | `:14-135` | model endpoints |
| `apps/desktop/src/api/skills.ts` | `:11-204` | skills endpoints |
| `apps/desktop/src/api/mcp.ts` | `:42-125` | MCP endpoints |
| `apps/desktop/src/api/cron.ts` | `:57-265` | cron endpoints |
| `apps/desktop/src/api/system.ts` | `:63-148`；`:266-367` | memory/curator/audio |
| `apps/desktop/src/api/config.ts` | `:90-195` | status/logs/config |
| `apps/desktop/src/api/profiles.ts` | `:14-162` | profiles |
| `apps/desktop/src/lib/voice-live.ts` | `:340-370`；`:755-790`；`:1135-1160` | voice-live status/session/release |
| `apps/desktop/src/lib/voice-stream.ts` | `:1-80` | transcribe-stream 协议 |
| `apps/desktop/src/lib/voice-client-direct.ts` | `:1-80` | client-direct 风险（provider key 在 renderer） |
| `apps/desktop/src/app/chat/composer/discard-lost-prompt.ts` | `:6-98` | prompt.resolve_unknown/resume_queue/cancel/steer_queued/replace_queued |
| `apps/desktop/src/api/client.ts` | `:808-810`；`:1000-1145`；`:1320-1362` | queue hold release、Stop pin、canonical redirect、ready/settled |

### 2.4 本地化
| 文件 | 重点行 | 内容 |
|---|---|---|
| `apps/shared/src/i18n.ts` | `:1-80`；`:81-164`；`:166-199` | override/merge、positional、flatten、endonyms/RTL |
| `web/src/i18n/context.tsx` | `:5-98` | 17 语言、localStorage、default en、applyDocumentLocale |
| `web/src/i18n/define-locale.ts` | `:1-12` | partial merge helper |
| `web/src/i18n/types.ts` | `:1-60` | Translations 接口 |
| `web/src/i18n/zh.ts` | `:1-80` | 全量 zh |
| `apps/desktop/src/i18n/catalog.ts` | `:1-28` | 9 bundled |
| `apps/desktop/src/i18n/languages.ts` | `:11-70`；`:133-220` | locale options、aliases、normalize |
| `apps/desktop/src/i18n/context.tsx` | `:57-70`；`:138-320` | display.language、infer OS locale、save/rollback |
| `apps/desktop/src/i18n/registry.ts` | `:1-180` | bundled/redesign/plugin/backend 分层、register/replace/unregister |
| `apps/desktop/src/i18n/backend-packs.ts` | `:1-139` | `i18n.languages`/`i18n.catalog` surface desktop、flat merge |
| `apps/desktop/src/i18n/profile-provider.tsx` | `:33-92` | profile/connection 切换时 sync/drop backend layer |
| `apps/desktop/src/i18n/plugin-i18n.ts` | `:1-80`、`:183-185` | 插件注册语言 |
| `apps/desktop/src/i18n/zh.ts` | `:1-40`；`:251-383`；`:3878-3888`；`:4465-4467` | 主题拆分、通知/审批、agent/provider 不一致 |
| `apps/desktop/src/i18n/zh_approval.ts` | `:1-80` | 审批动作/超时/文件夹/网络/设备 |
| `apps/desktop/src/i18n/zh_clarify.ts` | `:18` | clarify 未送达 |
| `apps/desktop/src/i18n/zh_error_codes.ts` | `:1-30` | 错误码 |
| `apps/desktop/src/i18n/zh_notifications.ts` | `:1-20` | native 通知 |
| `apps/shared/src/gateway-contract.generated.ts` | `:2192-2225`；`:7356-7358` | `LocaleSurface`、`i18n.catalog`/`i18n.languages` |

### 2.5 插件 catalog（仅作证据，不是客户端源码）
| 文件 | 重点行 | 内容 |
|---|---|---|
| `plugin-catalog/hermes-mobile-app-connector.yaml` | `:6`、`:9-12` | official/default 2.0.4；push/APNs/FCM、E2E、Live Activity、mobile_device 16 工具、privacy 契约 |
| `plugin-catalog/hermes-mobile-voice.yaml` | `:1-21` | **社区**插件；app 1.0.0–1.0.6 语音消息 + 自动转写失败标记；1.0.7 行为 |
| `plugin-catalog/hermes-mobile.yaml` | `:1-20` | **社区**适配器（非官方客户端） |

## 3. 官方测试（作为行为规格/移植源）

- `apps/shared/src/json-rpc-gateway-handshake.test.ts`（折叠、-32601 同 socket、hold、truncated、拒绝 cursor、open_requests、capability、client label、fold 无 ready）
- `apps/shared/src/json-rpc-gateway-replay.test.ts`（watermark、重放、live race、truncated、snapshot_required、epoch、cursor 淘汰）
- `apps/shared/src/json-rpc-channel.test.ts`（timeout/abort、any-inbound/response、迟到 tick、server request、open_requests、-32603/-32601）
- `apps/shared/src/json-rpc-gateway-connect.test.ts`（失败分类/close 码/socketFactory 抛错）
- `apps/shared/src/json-rpc-device-declaration.test.ts`（device 声明，Desktop 专用）
- `apps/shared/src/i18n.test.ts`（merge/positional/flatten）
- `apps/desktop/src/i18n/{catalog-completeness,backend-packs,registry}.test.ts`（语言完整性/后台 pack/分层）
- `apps/desktop/src/app/session/hooks/use-message-stream/{segment-identity-replay,replay-gap,interim-redelivery,duplicate-completion,duplicate-delivery-120104,duplicate-background-reply,redelivered-tool-events}.test.tsx`
- `apps/desktop/src/app/session/hooks/use-session-actions/{optimistic-user-dedup,restore-pending-approval,restore-pending-clarify,resume-*}.test.ts`

## 4. 未读/未覆盖（诚实边界）

- 未读 `apps/desktop/src/plugins/hermes-bots` 全部群聊/机器人逻辑（只读了少量 group-turns 的注释）；群聊不是本轮 M2 重点。
- 未读 `apps/desktop/src/app/capabilities/**` 全部 UI；只取端点/`plugins.manage` 行为。
- 未读 `web/src` 全部页面；只确认 Chat = PTY、ChatSidebar = sidecar + events feed、i18n 结构。
- 未读 `apps/shared/src/node/gateway-client.ts` 的完整 SSH/Node 客户端实现；SSH 仅按 shared 存在/契约提及。
- 未读 `gateway/**` Python 服务端实现（服务端/协议/许可证由另一执行单元负责）；本报告中的服务端语义来自 shared contract、客户端注释/测试。
- 未运行任何测试/服务；时长/行号均来自 pin 源文件。

## 5. 复核命令（只读）

```bash
cd /opt/data/nexus-hermeskit-research/upstream/hermes-agent
git rev-parse HEAD
git status --porcelain=v1
git ls-tree -d --name-only HEAD apps
# 只读查看（不物化工作区）：
git show 50deabc2083cf16e103438ed4bfc3db58cfff0fc:apps/shared/src/json-rpc-gateway.ts | sed -n '795,830p'
# 需要看 desktop/web 全文件时，仍用 git archive 到 /tmp，不改仓库：
rm -rf /tmp/review-client && mkdir /tmp/review-client
git archive HEAD apps/shared/src apps/desktop/src web/src | tar -x -C /tmp/review-client
```
