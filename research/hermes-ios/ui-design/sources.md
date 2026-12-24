# 来源、基线只读说明与证据索引

## 1. 基线与只读约束

- 研究产物：`/opt/data/nexus-hermeskit-research/ui-design/`。
- 现有 iOS worktree：`/opt/data/worktrees/nexus-hermeskit` @ `acdf83d`（分支 `feat/hermes-official-ios-integration`；core batch2 已提交）。
- 审计报告基线：`research/hermes-ios/AUDIT-REPORT.md` 记录基线 `12fa483`、审计 HEAD `4cb9371`；当前 worktree HEAD 为 `acdf83d`。本规格只读当前文件。
- core batch2 已提交 `acdf83d`（`ios/Modules/NexusHermesKit/Sources/NexusHermesKit/{Events,Sessions,Messages}/...` + Tests）；本规格按其内容引用。UI 开工应 pin 该 commit；后续 core 可能调整签名（见 `06-handoff.md`）。
- **未修改任何 Swift 源码/工程文件/资源**；只写入本目录。未运行 `swift`/`xcodebuild`（本机 Linux 无 Xcode；审计报告亦说明）。未复制官方资产。

## 2. 必读输入

### 2.1 M1/M2 研究
| 文件 | 用途 |
|---|---|
| `/opt/data/nexus-hermeskit-research/mobile-ux/01-feature-matrix.md` | 官方功能矩阵（96 项；页面/能力范围） |
| `/opt/data/nexus-hermeskit-research/mobile-ux/02-interaction-spec.md` | 12 条流程、六类状态模型（198-246 行）、防重复/丢任务/假进度、验收 |
| `/opt/data/nexus-hermeskit-research/mobile-ux/03-glossary-zh-hans.md` | 简体中文术语基线（本清单 739 key 的术语依据） |
| `/opt/data/nexus-hermeskit-research/mobile-ux/04-device-test-checklist.md` | 真机测试/脱敏/日志采集（M4 真机沿用） |
| `/opt/data/nexus-hermeskit-research/client-behavior/02-event-processing.md` | 事件/重放/恢复/合并（六态与消息行依据） |
| `/opt/data/nexus-hermeskit-research/client-behavior/03-interaction-control.md` | 发送/Stop/队列/审批/追问/会话/管理端点 |
| `/opt/data/nexus-hermeskit-research/client-behavior/04-localization.md` | 官方 Web/Desktop 资源结构、locale 映射、String Catalog 启示 |
| `/opt/data/nexus-hermeskit-research/client-behavior/05-state-machines-and-sequences.md` | 状态机/序列/关键帧/时序常量 |

### 2.2 现有 iOS 审计
| 文件 | 重点 |
|---|---|
| `research/hermes-ios/AUDIT-REPORT.md` | §0 结论、§1 架构/设计系统/本地化、§2 旧 Hermes 入口/问题、§3 能力缺口、§4 接入方案 |
| `research/hermes-ios/MODULE-MAP.md` | 模块责任、文件映射、UI/Store 拆分、验收方向 |
| `research/hermes-ios/TEST-PLAN.md` | 测试/CI 建议（M4 可参考） |
| `research/hermes-ios/README.md` | 目录说明 |

## 3. NexusCore 设计系统/旧 UI（只读）

| 文件 | 关键行 | 用途 |
|---|---|---|
| `ios/NexusCore/Sources/NexusCore/DesignSystem.swift` | `:54-85` 颜色/agent 色；`:88-118` `NexusTone`；`:120-148` spacing/radius/font；`:151-170` Haptics；`:173-188` StatusPill；`:190-209` ErrorBanner；`:211-222` LoadingRow；`:224-245` EmptyStateView；`:247-267` KeyValueRow；`:269-304` CopyButton/CopyablePathRow；`:306-326` SectionTitle/RowChevron；`:329-372` MarkdownText；`:375-461` 旧 ChatMessageBubble/StreamingBubble；`:473-489` NexusListRow/InlineMessage | 设计 token、复用/扩展/不复用决策（05） |
| `ios/NexusCore/Sources/NexusCore/SharedViews.swift` | `:35-92` UnlockSheet；`:95-...` AttachmentPreviewSheet；`:199-...` DeliverablePreviewSheet；`:333-...` NotificationDetailView；`:418/636` FileBrowser/FileContent | 旧组件 internal + AppModel 耦合；不复用 |
| `ios/NexusCore/Sources/NexusCore/ChatView.swift` | `:12-36` ChatRootView 引擎切换；`:596-898` HermesChatView 旧实现 | 现有 Hermes 入口/旧 UI 替换对象 |
| `ios/NexusCore/Sources/NexusCore/DotView.swift` | `:3-130` Dot 状态/在线/简报 | 旧 Hermes 入口/状态展示 |
| `ios/NexusCore/Sources/NexusCore/RootView.swift` | `:31-64` MainTabs；`:79-181` Login/Lock | 现有 5 Tab/登录/锁屏集成 |
| `ios/NexusCore/Sources/NexusCore/Models.swift` | `:182-197` 旧 ChatMessage；`:245` AttachmentItem；`:1200` nexusClock | 旧消息模型；新 core 模型不同 |
| `ios/NexusCore/Sources/NexusCore/APIClient.swift` | `:235` NexusPlatform | CopyButton 依赖；迁移设计系统需处理 |
| `ios/project.yml` | `:1-60` deployment iOS 16、targets、依赖 | 部署版本/集成 |
| `ios/NexusCore/Package.swift` | `:1-17` `defaultLocalization: "zh-Hans"` | 现有本地化声明但无资源 |
| `ios/Modules/NexusHermesKit/Package.swift` | `:1-35` Foundation-only、`NexusHermesKitUI` 留待 M4、`defaultLocalization` | UI 包边界 |

## 4. NexusHermesKit 当前 core batch2（只读）

| 文件 | 关键行/声明 | 用途 |
|---|---|---|
| `Events/HermesStatus.swift` | `:3-26` 连接/网络/服务端/生成/工具/后台枚举；`:48-90` `HermesStatusSnapshot`；`:92-120` `HermesDiagnostics` | 六类状态/诊断数据源 |
| `Events/HermesClient.swift` | `:4-85` 配置（超时/重连/身份）；`:87-160` actor/依赖；`:163-192` events/status/connection streams；`:214-244` status/diagnostics；`:246-292` 六态聚合；`:302-333` connect/disconnect/reconnect；`:580-678` 事件路由/应用 | UI 模型/连接/状态 |
| `Events/HermesClient+Actions.swift` | `:1-100` refreshSessions/search/HTTP fallback；`:107-160` createSession/resumeSession；`:224-233` switchSession；`:235-260` loadTranscript；`:262-330` mutate/rename/archive/delete/model/reasoning；`:333-543` send/retry/stop/steer/redirect/cancelQueued/background；`:545-705` answerApproval/answerClarify/cancel/expire | P0/P1 动作 API |
| `Events/InteractionStore.swift` | `:3-24` kind/source/state；`:26-79` `PendingInteraction`；`:83-130` pending/all/query；`:128-...` parkApproval/parkClarify/restoreOpenRequests/handleServerRequest/begin/finish/fail/cancel/expire | 审批/追问卡数据/状态 |
| `Events/EventGate.swift` | `:1-30` watermark；`:56-132` replay/accept/complete/clear/advance/epoch | 重放/水位（UI 不直接操作，但诊断/刷新依赖） |
| `Protocol/ServerRequests.swift` | `:51-97` `ApprovalRequest` 字段；`:99-126` `ClarifyQuestion`/`ClarifyRequest`；`:128-136` reply | 审批/追问卡字段；注意缺 `allow_permanent`/`smart_denied`/`why`/`effect` |
| `Protocol/Methods.swift` | `:5-25` `GatewayMethod`；`:34-54` ClientIdentity/CanonicalAttachment；`:62-100` runtime describe/hello；`:...` session/prompt params | API 能力边界/缺口 |
| `Messages/MessageModels.swift` | `:3-24` ChatRole/MessageLifecycle/ToolPhase；`:26-81` `ToolCallState`；`:83-151` `ChatMessage`；`:153-169` `BackgroundCompletion`；`:171-205` `TurnState` | 消息/工具/后台 UI 模型 |
| `Messages/MessageStore.swift` | `:29-81` messages/turnState/statusText/background；`:91-163` optimistic/ack/fail；`:163-790` event apply；`:781-870` merge history/snapshot/transcript | 消息数据源 |
| `Sessions/SessionModels.swift` | `:4-54` `SessionSummary`；`:56-100` init；`:102-153` `SessionRuntime`；`:155-179` `SessionListPage`/`TranscriptPage` | 会话列表/详情模型 |
| `Sessions/SessionStore.swift` | `:10-34` active/runtime/attach；`:49-203` apply/event/watermark/revision/remove/status | 会话状态 |
| `Sessions/SessionCatalog.swift` | `:10-89` sessions/cursor/apply/upsert/session/rename/remove/filtered | 列表/搜索本地过滤 |
| `Events/HermesClient.swift` | `:246-292` 六态聚合；`:580-678` 事件→stores | 六态不混用依据 |
| `README.md` | 公共 API 摘要/范围限制 | 注意部分描述已落后于已提交 batch2（如握手/重放已实现）；以代码为准 |

## 5. 本地化/文案依据

- `mobile-ux/03-glossary-zh-hans.md`：术语种子（`zh-Hans`/`zh` 映射、核心术语、保留英文、资源层方案）。
- `client-behavior/04-localization.md`：官方 Web/Desktop 的 locale id/资源结构/术语混用对照。
- 现有代码硬编码中文：`DesignSystem.swift`（`重试`/`复制`/`代码`/`已中断`/`附件`）、`SharedViews.swift`（`访问口令`/`取消`等）、`ChatView.swift`/`DotView.swift`（`新会话`/`在线`/`离线`等）、`RootView.swift`（`正在连接…`等）。新 UI 用 `copy-keys.json`。
- 仓库无 `.xcstrings`/`.strings`（`find` 无结果）；`Package.swift` 的 `defaultLocalization: "zh-Hans"` 只是声明。
- `copy-keys.json` 739 key，生成脚本为临时工具（未写入仓库）；分类/占位符/术语见 `04-copy-keys.md`。

## 6. 未读/未覆盖（诚实边界）

- 未读 `ios/NexusCore` 全部 View（仅 DesignSystem/SharedViews/ChatView/DotView/RootView/Models 关键段）；未读 `AppModel+Chat`/`AppModel+Dot`/`AppModel+Operations` 全量（审计报告已有摘要）。
- 未读 `ios/Modules/NexusHermesKit` 全部测试/Transport 实现；只读公共 API/模型/关键事件路由。
- 未运行 Swift 编译/测试/模拟器；UI 规格未在设备上验证。
- 未读 `research/hermes-ios/AUDIT-REPORT.md` 全部 369 行（读了 1-215 与关键摘要）；未读 `TEST-PLAN.md` 全量。
- 未设计 App Store 元数据/官方品牌资产；未设计 Device Access（待 M1 冲突解决）；未设计完整账号/订阅/商店流程（仅预留 key）。

## 7. 复核命令（只读）

```bash
cd /opt/data/worktrees/nexus-hermeskit
git status --porcelain=v1
# 现有组件/设计 token
sed -n '54,118p' ios/NexusCore/Sources/NexusCore/DesignSystem.swift
sed -n '173,245p' ios/NexusCore/Sources/NexusCore/DesignSystem.swift
# 当前 core 状态/动作/模型
sed -n '1,120p' ios/Modules/NexusHermesKit/Sources/NexusHermesKit/Events/HermesStatus.swift
grep -n "func \(send\|stop\|steer\|redirect\|answerApproval\|answerClarify\|createSession\|resumeSession\|switchSession\|diagnostics\)" ios/Modules/NexusHermesKit/Sources/NexusHermesKit/Events/*.swift
# 文案键统计
python3 - <<'PY'
import json
d=json.load(open('/opt/data/nexus-hermeskit-research/ui-design/copy-keys.json'))
print(d['count'], d['keys'][0])
PY
```
