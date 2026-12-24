# M4 前置 · SwiftUI 界面规格、验收用例与文案键清单

- 任务：`tsk_605a160697`；承接 M1/M2（`mobile-ux/`、`client-behavior/`）与现有 iOS 审计（`research/hermes-ios/`）。
- 只读研究：未修改 Swift 源码、未改仓库/生产、未复制官方 logo/截图/图标/文案资产；只写入 `/opt/data/nexus-hermeskit-research/ui-design/`。
- 基线：`/opt/data/worktrees/nexus-hermeskit` @ `acdf83d`（core batch2 已提交：连接编排、会话/消息/事件状态机、重连重放、审批追问；本规格以该 commit 的类型/API 为准，并标注缺口）。
- 现有本地化：`NexusCore`/`NexusHermesKit` 的 `Package.swift` 声明 `defaultLocalization: "zh-Hans"`，但仓库**没有** `.xcstrings`/`.strings`；现有 UI 全部硬编码中文。本清单是新建 String Catalog 的种子。

## 一、结论先行

1. **Hermes 工作区放在现有 `对话` Tab 的 Hermes 引擎下**，替换 `HermesChatView`；P0 不新增第 6 个 Tab。`HermesWorkspaceView` 复用外层 `NavigationStack`；`HermesRootView` 是独立入口/未来 Tab 的包装。根页面是会话列表（新建/搜索/切换/服务器-智能体/诊断/设置），点会话进入对话。
2. **P0 核心闭环**：会话列表 → 对话 → 发送/流式/停止/引导/排队/编辑重发 → 工具时间线 → 审批/追问 → 连接横幅/空错加载 → 键盘/滚动/防重复/防假进度。**P0 36 条验收用例**（`03-acceptance-cases.md`），其中编辑重发依赖 core `rewind`（缺口，见 06）；若 core 未就绪，P0 先隐藏入口，不伪造。
3. **六类状态分开**：网/服只进连接横幅与诊断；请进消息/发送状态；生进 `TurnState`/气泡；工进工具行；后进后台徽标/完成卡。横幅优先级：网络离线 > 认证过期 > 服务器不可用 > 重连中 > 部分可用；不把“生成中/工具运行”塞进离线横幅。
4. **现有设计系统**：复用 `DesignSystem.swift` 的 token（颜色/间距/圆角/字体/触觉）+ `StatusPill`/`ErrorBanner`/`LoadingRow`/`EmptyStateView`/`SectionTitle`/`MarkdownText`/`InlineMessage`/`CopyButton`；**不复用** `ChatMessageBubble`/`StreamingBubble`（旧 `ChatMessage` 模型 + 硬编码）和 `SharedViews` 的 `UnlockSheet`/`AttachmentPreviewSheet`（internal + `AppModel` 耦合）。新写消息/工具/审批/追问/队列/连接横幅/诊断/设置组件。
5. **文案键 739 个**（`copy-keys.json`/`copy-keys.md`）：导航 25、标题 16、按钮 86、标签 301、状态 96、错误 71、权限 18、通知 32、空状态 33、帮助 27、占位符 6、无障碍 28。术语按 M1-03：智能体/子智能体、会话/对话、审批/允许/拒绝、服务商、定时任务、实时语音/语音消息/听写/朗读、配对、实时活动/灵动岛/锁定屏幕。动态内容（标题/模型/工具名/路径/正文/结果/日期）不翻译；占位符保留出现次数。
6. **依赖现状**：P0 主要用现有 `HermesClient`/stores（`refreshSessions`、`send`、`stop`、`steer`、`redirect`、`cancelQueued`、`answerApproval`、`answerClarify`、`mutateSession`、`diagnostics` 等）；P0 缺口：`rewind`/edit-resend、认证过期显式状态、`NWPathMonitor`、交互过期 ticker、`prompt.resume_queue`。P1/P2 能力（模型目录/Skills/MCP/插件/定时/语音/附件/通知/实时活动/多服务器/智能体目录）当前 core **没有**，本规格用 service 接口假设 + `capability.unavailable` 空态，**不用旧 `APIClient`/`AppModel` 私接**。
7. **设计系统迁移**：P0 可临时依赖 `NexusCore` 仅取 public DesignSystem（禁止 `AppModel`/旧模型）；P1 建议抽 `NexusDesignSystem`（token + 通用组件），`NexusCore` 与 `NexusHermesKitUI` 共同依赖，去掉 UI→NexusCore；`DesignSystem.swift` 不能整文件搬（消息气泡依赖旧模型）。
8. **不改 Swift 源码**；本交付只给规格/用例/文案/依赖。M4 后续按 `03` 验收，M3/core 按 `06` 补 API。

## 二、页面/组件清单（摘要）

| 优先级 | 页面/组件 | 文件建议 |
|---|---|---|
| P0 | 会话列表 `HermesSessionsView`（含连接横幅、待处理 banner、空/加载/错误） | `Sessions/HermesSessionsView.swift`、`HermesSessionRow.swift` |
| P0 | 对话页 `HermesConversationView`（消息、composer、队列、审批/追问、滚动） | `Conversation/*` |
| P0 | 工具时间线 `HermesToolTimelineView`/`HermesToolRow` | `Conversation/HermesToolTimelineView.swift` |
| P0 | 审批/追问卡 `HermesApprovalCard`/`HermesClarifyCard` | `Interactions/*` |
| P0 | 连接横幅 `HermesConnectionBanner` + 状态组件 | `Components/HermesConnectionBanner.swift` |
| P0 | 空/错/加载 `HermesStateViews` | `Components/HermesStateViews.swift` |
| P1 | 搜索、会话管理、服务器/智能体切换、连接诊断、设置、模型、Skills、MCP、插件、定时任务（+ 可选记忆/服务商/API key/配置） | `Sessions/*`、`Settings/*`、`Diagnostics/*` |
| P2 | 语音、附件、通知、实时活动；Device Access 暂缓 | `Voice/*`、`Attachments/*`、`Notifications/*` |

- 逐页目的/入口/出口/数据源/六态/视图拆分/DesignSystem 复用：见 `01-information-architecture.md`。
- SwiftUI 视图树、`HermesWorkspaceModel`、键盘/滚动/可访问性：见 `02-swiftui-view-spec.md`。
- 36 条 P0 + 18 条 P1 + 10 条 P2 Given/When/Then：见 `03-acceptance-cases.md`。

## 三、交付文件

| 文件 | 内容 |
|---|---|
| `README.md` | 结论、页面/组件清单、决策、风险、文件索引 |
| `01-information-architecture.md` | 导航总图、P0/P1/P2 逐页清单（目的/入口/数据源/六态/文件/DS） |
| `02-swiftui-view-spec.md` | `HermesWorkspaceModel`、视图树、消息/工具/审批/追问/composer/诊断、键盘/滚动/无障碍、文件树 |
| `03-acceptance-cases.md` | P0 36 / P1 18 / P2 10 验收用例（Given/When/Then） |
| `04-copy-keys.md` | 文案使用说明、术语对照、动态内容、String Catalog 交付检查 |
| `copy-keys.json` | 739 个 key（en/zh-Hans/category/placeholders/notes），供 UI worker 导入 String Catalog |
| `copy-keys.md` | 同上的可读表格 |
| `05-design-system-mapping.md` | 现有组件复用/扩展/不复用/迁移决策；token；新组件清单；禁止事项 |
| `06-handoff.md` | P0/P1/P2 依赖、现有 core API、缺口/假设、实施顺序、风险/待确认 |
| `sources.md` | 只读来源与证据位置、未读边界 |

## 四、设计系统复用决策（摘要）

- **直接复用**：`Color.nexus*`、`NexusTone`、`NexusSpace`、`NexusRadius`、`NexusFont`、`Haptics`、`StatusPill`、`LoadingRow`、`EmptyStateView`、`SectionTitle`、`RowChevron`、`InlineMessage`、`NexusListRow`、`MarkdownText`（P0 基础 Markdown/代码）、`CopyButton`（传本地化 label）。
- **扩展后复用**：`ErrorBanner` 加 `retryTitle`；`KeyValueRow` 加 `missingText`；`MarkdownText` 加 `codeLabel`/`copyLabel`（P0 可先包一层 `HermesErrorBanner`/`HermesMarkdownText`）。
- **不复用**：`ChatMessageBubble`/`StreamingBubble`（旧 `NexusCore.ChatMessage` + 硬编码）；`SharedViews.UnlockSheet`/`AttachmentPreviewSheet`/`DeliverablePreviewSheet`/`NotificationDetailView`（internal + `AppModel` 耦合）；`FileBrowserView`（P2 可选，先解耦）。
- **迁移**：P0 临时允许 UI 依赖 `NexusCore` 仅取 public DesignSystem；P1 抽 `NexusDesignSystem`（token + 通用组件），`NexusCore`/`NexusHermesKitUI` 共同依赖；消息气泡/旧模型留在 `NexusCore`。
- **资产**：只用 SF Symbols/现有 Nexus 色；不复制官方 logo/截图/图标/字体/文案资产。

## 五、待确认/风险（摘要）

- **core batch2 已提交 `acdf83d`**：UI 开工以该 commit 为准；后续 core 仍可能调整签名，需 pin/同步。
- **编辑重发**：core 无 `rewind` 辅助；`ChatMessage` 无 `rowId`；P0-14 依赖补 API，否则先隐藏。
- **认证过期**：core 无显式 auth 状态/错误码；横幅需用 `lastError`/`NexusHermesError` 映射，建议 core 补。
- **多服务器/智能体**：core 单 `serverURL`，无 registry/profile catalog；P1 依赖假设 API；P0 只显示当前。
- **能力/语音/附件/通知/实时活动**：core 无 service；P1/P2 用 `capability.unavailable`/隐藏，不伪造；附件 `CanonicalAttachment` 已有但无上传 API。
- **通知内审批/Live Activity/Device Access/语音 STT/分享扩展**：M1 公开冲突/待真机；Device Access 暂缓，待 FAQ/Tools 冲突解决。
- **服务端 `source=mobile`/`surface=mobile`**：待服务端确认；core 当前 `source:"gui"`；UI 不自行改。
- **根页面**：本规格用会话列表；若产品要“继续上次会话”，可加列表顶部卡片，不改导航结构。
- **文案**：739 keys 为种子；英文复数/App Store 元数据/服务端文案/Device Access 未包含；若产品采用 Desktop“Approve=批准”需另加 key 并全局评审。

## 六、下一步

1. **M3/core**：按 `06-handoff.md` 补 P0 缺口（rewind、auth、network/expiry 可选、`prompt.resume_queue`）与 P1/P2 service；以 `acdf83d` 为 pin，按需补 P0 缺口与 P1/P2 service。
2. **UI worker**：先做 P0 骨架 + 会话/对话/工具/审批/追问/横幅；用 `copy-keys.json` 建 String Catalog；按 `03` 写 mock/单测；真机补键盘/滚动/审批/断线。
3. **M4**：按 `03` 验收；真机按 M1 `04-device-test-checklist.md` 补通知/Live Activity/语音/分享/中文；不复制官方资产。
