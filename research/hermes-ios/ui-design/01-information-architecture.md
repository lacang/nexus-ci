# 01 · 信息架构与页面清单

- 范围：`NexusHermesKitUI` 的 Hermes 工作区（iOS 16+，SwiftUI）。只写规格；不改 Swift 源码。
- 输入：M1 功能矩阵/交互规范、M2 客户端行为、现有 iOS 审计、`NexusHermesKit` 公共 API、`NexusCore` 设计系统。
- 关键约束：现有 App 是 5 个 Tab（Dot / 对话 / 任务 / 工程 / 设备），Hermes 是 `对话` 引擎之一（`ChatRootView.swift:12-36`）。**P0 不新增第 6 个 Tab**；把 `HermesChatView` 替换为 `HermesWorkspaceView`，作为 `对话 → Hermes` 的完整工作区。未来若产品确认，可把 `HermesRootView` 独立成 Tab。

## 1. 导航总图

```mermaid
flowchart LR
    APP[MainTabs] --> DOT[Dot]
    APP --> CHAT[对话]
    APP --> TASKS[任务]
    APP --> PROJ[工程]
    APP --> DEV[设备]
    CHAT --> ENGINE[引擎选择条]
    ENGINE --> HERMES[HermesWorkspaceView]
    HERMES --> SESSIONS[HermesSessionsView]
    SESSIONS --> CONV[HermesConversationView]
    SESSIONS --> SEARCH[HermesSessionSearchView]
    SESSIONS --> MANAGE[HermesSessionManagementView]
    SESSIONS --> SERVERS[HermesServerAgentSwitcherView]
    SESSIONS --> DIAG[HermesDiagnosticsView]
    SESSIONS --> SETTINGS[HermesSettingsView]
    SETTINGS --> MODELS[模型]
    SETTINGS --> SKILLS[Skills]
    SETTINGS --> MCP[MCP]
    SETTINGS --> PLUGINS[插件]
    SETTINGS --> AUTO[定时任务]
    SETTINGS --> VOICE[语音]
    SETTINGS --> ATTACH[附件与分享]
    SETTINGS --> NOTIF[通知/实时活动]
```

- `HermesRootView`：独立 `NavigationStack` 版本，供预览/未来独立 Tab。
- `HermesWorkspaceView`：无自己的 `NavigationStack`，嵌入 `ChatRootView` 已有的 NavigationStack（避免嵌套导航）；`NavigationLink`/`navigationDestination` 推入会话、搜索、管理、设置；服务器切换/诊断用 sheet 或 push（推荐 sheet，保持会话上下文）。
- 路由枚举（建议 `HermesRoute`）：`conversation(sessionID)`、`search`、`sessionManage(sessionID)`、`diagnostics`、`settings`、`models(sessionID)`、`skills`、`mcp`、`plugins`、`automations`、`voice`、`attachments`、`notifications`、`liveActivity`、`about`。
- 根页面工具栏：左 `HermesServerAgentChip`（当前服务器/智能体/连接状态）；右：搜索、新建、更多（连接诊断、设置）。会话页工具栏：标题（可点开管理）、更多（重命名/固定/归档/删除/会话设置/诊断）。

## 2. 六类状态的呈现规则（全页面统一）

> 缩写：**网**=网络、**服**=服务端可用性、**请**=当前请求、**生**=模型生成、**工**=工具执行、**后**=后台任务。六类必须来自 `HermesStatusSnapshot` / `MessageStore` / `SessionStore` / `InteractionStore`，**不能互相覆盖**。

| 状态 | 数据源 | 呈现位置 | 禁止 |
|---|---|---|---|
| 网 | `HermesStatusSnapshot.network`（`NetworkStatus`；`HermesClient.setNetworkStatus`，由 `NWPathMonitor` 驱动） | 根/会话顶部细横幅；诊断页“网络”行 | 把网络离线显示成“服务器故障”；把 `network.unknown` 当离线 |
| 服 | `HermesStatusSnapshot.connection`/`server`（`HermesConnectionState`/`ServerStatus`）+ `lastError` | 顶部连接横幅；服务器 chip；诊断页 | 用“在线”替代“可用”；认证过期不提示重登 |
| 请 | `HermesStatusSnapshot.inFlightRequests`；`ChatMessage.status`/`MessageLifecycle` | 发送中的消息行、composer 发送态；诊断页计数 | 全局转圈；把已发出当已送达；重试重复发送 |
| 生 | `MessageStore.turnState(for:)`（`TurnState`）；`ChatMessage.status` | 会话行 running/needs you；消息气泡“生成中/思考中”；诊断页 | 用连接状态表示生成；用本地计时伪造生成；停止后仍显示生成 |
| 工 | `ChatMessage.toolCalls` 的 `ToolCallState.phase/progress`；`MessageStore.hasRunningTools` | 工具时间线行；诊断页“工具执行” | 把 `tool.generating` 当真实工具行；工具失败显示“完成”；无依据百分比 |
| 后 | `MessageStore.backgroundCompletions`/`backgroundTaskIDs`；`HermesStatusSnapshot.backgroundTasks` | 会话行“后台任务”徽标；消息内后台完成卡；诊断页 | 把后台任务当当前 turn；Stop 时杀后台；重复通知 |

**组合规则**：
- 网离线 + 服 unknown → 只显示“网络不可用”；不显示“服务器不可用”。
- 网在线 + 服不可用 → 显示“无法连接服务器”；不显示“生成中”。
- 生成中 + 工具运行中 → 气泡显示“生成中”，工具行显示“运行中”；不合并成一个“运行中”。
- 等待审批/追问 → 工具/交互卡显示“等待你的审批/回答”；会话行 `needs you`；不显示“生成中”。
- 后台任务运行 + 当前 turn 空闲 → 只显示后台徽标/完成卡；不把会话标成生成中。
- 连接断开但有缓存 → 保留已加载消息；显示离线/重连横幅；不显示假“已发送”。

## 3. P0 页面（核心对话闭环）

| ID | 页面 | 目的 | 入口 / 出口 | 数据来源（NexusHermesKit API/Store） | 六态呈现 | SwiftUI 拆分与建议文件（`NexusHermesKitUI/**`） | 复用 / 新增 DesignSystem |
|---|---|---|---|---|---|---|---|
| P0-1 | **Hermes 会话列表** `HermesSessionsView` | 选择/新建/搜索/管理会话；看当前服务器/智能体/连接/待处理 | 入口：`对话 → Hermes`（替换 `HermesChatView`）；出口：点会话 → 会话页；新建 → 会话页；工具 → 搜索/服务器/诊断/设置 | `client.refreshSessions` → `catalog.sessions`/`catalog.filtered`；`sessionStore.activeSessionID`；`messageStore.turnState`/`hasRunningTurn`；`interactionStore.pending`；`statusStream`；`connectionStateStream` | 网/服：顶部横幅 + 服务器 chip；请：行内“发送中”不适用（列表只显示会话）；生：行内 running/needs you；工：不显示；后：行内后台徽标（如有） | `HermesSessionsView` + `HermesSessionRow` + `HermesConnectionBanner` + `HermesServerAgentChip` + `HermesPendingBanner`；`Sessions/HermesSessionsView.swift`、`HermesSessionRow.swift`、`HermesSessionListModel.swift` | 复用 `EmptyStateView`、`LoadingRow`、`ErrorBanner`（本地化包装）、`StatusPill`、`NexusListRow`、`NexusSpace`/`Font`/`Color`；新增 `HermesConnectionBanner`、`HermesServerAgentChip`、`HermesPendingBanner`、`HermesSessionRow` |
| P0-2 | **Hermes 对话页** `HermesConversationView` | 查看/发送/停止/引导/排队/编辑重发/审批/追问 | 入口：会话列表；出口：返回列表；更多 → 管理/诊断/设置；审批/追问内联 | `messageStore.messages(for:)`、`turnState(for:)`、`statusText(for:)`、`backgroundCompletions`；`interactionStore.pending(sessionID:)`；`sessionStore.runtime`；`client.send/retrySubmit/stop/steer/redirect/cancelQueued/answerApproval/answerClarify/mutateSession/loadTranscript` | 全部六态：顶部连接横幅（网/服）；消息行（请/生/工）；后台完成卡（后）；审批/追问卡（等待输入）；诊断入口 | `HermesConversationView` + `HermesMessageList` + `HermesMessageRow` + `HermesComposerView` + `HermesQueuePanel` + `HermesApprovalCard` + `HermesClarifyCard` + `HermesToolTimelineView`；`Conversation/*`、`Interactions/*` | 复用 `MarkdownText`（P0 基础）、`StatusPill`、`ErrorBanner`、`EmptyStateView`、`LoadingRow`、`SectionTitle`；新增 `HermesMessageRow`、`HermesStreamingBubble`、`HermesComposerView`、`HermesToolTimelineView`、`HermesApprovalCard`、`HermesClarifyCard`、`HermesQueuePanel`、`HermesScrollToBottomButton` |
| P0-3 | **工具调用时间线** `HermesToolTimelineView` | 展示工具名/阶段/参数/结果/错误/耗时/进度，支持折叠与重试引导 | 入口：消息气泡内/下方；出口：展开/收起；失败 → 让智能体重试 | `ChatMessage.toolCalls`（`ToolCallState`）；`ToolPhase`；`MessageStore.hasRunningTools`；`client.send` 发送重试请求 | 工：running/completed/failed/cancelled/awaiting approval；请/生：不在此组件显示；后：不显示 | `HermesToolTimelineView` + `HermesToolRow` + `HermesToolDetailView`；`Conversation/HermesToolTimelineView.swift`、`HermesToolRow.swift` | 复用 `SectionTitle`、`CopyButton`、`InlineMessage`、`NexusSpace`/`Font`/`Color`；新增 `HermesToolRow`（`ToolCallState` 专用，不复用旧 `ChatMessageBubble`） |
| P0-4 | **审批 / 追问卡片** `HermesApprovalCard` / `HermesClarifyCard` | 在会话内回答审批/追问；显示超时/多端已处理/失败 | 入口：`InteractionStore.pending`（canonical prompt/legacy/open_requests）；出口：回答/拒绝/取消/超时/其他端 settled → 卡片消失 | `interactionStore.pending(sessionID:)`；`PendingInteraction`（`ApprovalRequest`/`ClarifyRequest`）；`client.answerApproval/answerClarify/cancelInteraction/expireInteractions` | 请/生：不显示；工：审批关联工具行“等待审批”；审批/追问卡：等待/提交中/已超时/已由其他端处理/失败；网/服：断线时卡保留但提交按钮禁用/提示重连 | `HermesApprovalCard`、`HermesClarifyCard`、`HermesInteractionError`；`Interactions/*` | 复用 `StatusPill`、`ErrorBanner`、`SectionTitle`、`CopyButton`、`NexusSpace`；新增 `HermesApprovalCard`、`HermesClarifyCard`（不复用旧 `UnlockSheet`/`Approval` 视图） |
| P0-5 | **连接/状态横幅** `HermesConnectionBanner` | 在根/会话页显示网/服异常、重连、认证过期；不混入生成/工具 | 入口：根/会话顶部；出口：重试（`reconnectNow`）/诊断；认证 → 现有登录流程 | `HermesStatusSnapshot`；`HermesDiagnostics.lastError`；`client.reconnectNow`/`connect` | 网/服：只显示网络/服务端/认证/重连；不显示生/工/后；`inFlight` 不在此处（除非请求超时错误） | `HermesConnectionBanner`、`HermesConnectionBannerModel`；`Diagnostics/HermesConnectionBanner.swift` | 复用 `ErrorBanner` 结构/颜色、`StatusPill`；新增 `HermesConnectionBanner`（本地化重试标题、不同状态颜色/图标） |
| P0-6 | **空/加载/错误状态** | 各页统一空态、加载、错误+重试 | 各页 | 由页面模型传入；`NexusHermesError` 映射到 `error.*` key | 只表达当前页面/请求；不伪造进度 | `HermesStateViews`（`HermesEmptyState`、`HermesLoadingState`、`HermesErrorState`）；`Components/HermesStateViews.swift` | 复用 `EmptyStateView`、`LoadingRow`、`ErrorBanner`；新增本地化 wrapper（重试标题、错误详情复制） |

## 4. P1 页面（会话管理 / 能力 / 设置）

| ID | 页面 | 目的 | 入口 / 出口 | 数据来源 | 六态呈现 | 视图拆分/文件 | DS 复用/新增 |
|---|---|---|---|---|---|---|---|
| P1-1 | **会话搜索** `HermesSessionSearchView` | 本地标题过滤 + 服务端全文搜索 | 根工具栏搜索；返回列表；点结果 → 会话 | `catalog.filtered(query:)`；`client.searchSessions(query:profile:)`；`SessionSummary` | 网/服：搜索失败错误；请：搜索中；生/工/后：不显示 | `HermesSessionSearchView` + `HermesSearchResultRow`；`Sessions/HermesSessionSearchView.swift` | 复用 `EmptyStateView`、`LoadingRow`、`ErrorBanner`、`NexusListRow`；新增 `HermesSearchField`（或系统 `.searchable`） |
| P1-2 | **会话管理** `HermesSessionManagementView` | 重命名/固定/归档/删除；查看模型/来源/时间 | 会话行 context menu 或会话页“更多”；返回 | `client.renameSession/archiveSession/deleteSession/mutateSession`；`catalog`；`SessionSummary`；`SessionRuntime` | 请：操作中；网/服：失败错误；生：当前 running 提示（不可删除运行中？按服务端）；工/后：不显示 | `HermesSessionManagementView` + `HermesRenameSheet` + `HermesDeleteConfirm`；`Sessions/*` | 复用 `SectionTitle`、`KeyValueRow`、`CopyButton`、`ErrorBanner`；新增 `HermesRenameSheet`、`HermesDeleteConfirm` |
| P1-3 | **服务器与智能体切换** `HermesServerAgentSwitcherView` | 查看/切换当前服务器、智能体/配置档案；连接状态；添加/编辑/删除服务器 | 根服务器 chip / 设置；sheet 或 push；返回 | 当前 `HermesClient.configuration.serverURL`；`runtime.describe`（`profileID`）；**假设** `HermesServerRegistry`（多服务器列表/添加/删除）、`HermesProfileCatalog`（智能体列表）；`HermesStatusSnapshot` | 网/服：当前服务器状态、连接中/失败；请/生/工/后：不显示；切换中显示请求态 | `HermesServerAgentSwitcherView` + `HermesServerRow` + `HermesAgentRow` + `HermesAddServerSheet`；`Settings/HermesServerAgentSwitcherView.swift` | 复用 `SectionTitle`、`StatusPill`、`ErrorBanner`、`EmptyStateView`、`KeyValueRow`；新增 `HermesServerRow`、`HermesAgentRow`、`HermesAddServerSheet` |
| P1-4 | **连接诊断** `HermesDiagnosticsView` | 展示六态、连接/协议线路、握手、能力、水位、待处理交互、已附加会话、最近错误；重连/复制诊断 | 根“更多”/连接横幅/设置；返回 | `client.diagnostics()`（`HermesDiagnostics`）；`statusStream`；`connectionStateStream`；`sessionStore.attachedSessions`；`interactionStore.pending`；`eventGate` | 全部六态：分块展示；不混用；网络/服务端/认证/请求/生成/工具/后台各有独立行；不显示 token/ticket/消息正文 | `HermesDiagnosticsView` + `HermesDiagnosticsSection`；`Diagnostics/*` | 复用 `SectionTitle`、`KeyValueRow`、`StatusPill`、`CopyButton`、`ErrorBanner`、`EmptyStateView`；新增 `HermesDiagnosticsSection`、`HermesDiagnosticsCopy`（只复制脱敏字段） |
| P1-5 | **设置** `HermesSettingsView` | 设置入口：连接、能力、智能体、通知、语音、附件、关于 | 根“更多”/会话菜单；进入子页；返回 | `HermesStatusSnapshot`；`HermesDiagnostics`；`client` 能力；`AppModel`/App 配置（服务器/账户）作为 app-level 依赖 | 网/服：当前连接状态；请：加载设置；生/工/后：不显示 | `HermesSettingsView` + `HermesSettingsRow`；`Settings/*` | 复用 `SectionTitle`、`RowChevron`、`NexusListRow`、`StatusPill`；新增 `HermesSettingsRow` |
| P1-6 | **模型选择** `HermesModelPickerView` | 当前会话模型/推理强度/快速模式 | 会话菜单/设置；返回；保存后回会话 | `SessionSummary.model`/`SessionRuntime`；`client.setSessionModel/setSessionReasoning`；**假设** `HermesCapabilitiesService.modelCatalog(sessionID:)`（模型/服务商/推理选项）；缺失时显示“模型目录不可用” | 请：加载/保存中；网/服：加载/保存失败；生：当前 running 时禁止切换或提示；工/后：不显示 | `HermesModelPickerView` + `HermesModelRow` + `HermesReasoningPicker`；`Settings/HermesModelPickerView.swift` | 复用 `SectionTitle`、`KeyValueRow`、`StatusPill`、`ErrorBanner`、`EmptyStateView`；新增 `HermesModelRow`、`HermesReasoningPicker` |
| P1-7 | **Skills** `HermesSkillsView` | 查看/启用/禁用/安装/卸载技能 | 设置；返回 | **假设** `HermesCapabilitiesService.skills()`/`setSkillEnabled`/`installSkill`/`uninstallSkill`；当前 core 无 | 请/网/服：加载/操作错误；其他不显示 | `HermesSkillsView` + `HermesSkillRow`；`Settings/HermesSkillsView.swift` | 复用 `SectionTitle`、`StatusPill`、`ErrorBanner`、`EmptyStateView`；新增 `HermesSkillRow` |
| P1-8 | **MCP** `HermesMCPView` | 查看/添加/测试/启停/删除 MCP 服务器 | 设置；返回 | **假设** `HermesCapabilitiesService.mcpServers()`/`saveMCPServer`/`testMCPServer`/`setMCPEnabled`/`deleteMCPServer` | 请/网/服：加载/测试/保存状态；其他不显示 | `HermesMCPView` + `HermesMCPRow` + `HermesMCPEditor`；`Settings/HermesMCPView.swift` | 复用 `SectionTitle`、`StatusPill`、`ErrorBanner`、`EmptyStateView`、`KeyValueRow`；新增 `HermesMCPRow`、`HermesMCPEditor` |
| P1-9 | **插件** `HermesPluginsView` | 查看/启用/禁用/更新/安装/移除插件 | 设置；返回 | **假设** `HermesCapabilitiesService.plugins()`/`setPluginEnabled`/`updatePlugin`/`installPlugin`/`removePlugin` | 请/网/服：加载/操作错误；其他不显示 | `HermesPluginsView` + `HermesPluginRow`；`Settings/HermesPluginsView.swift` | 复用 `SectionTitle`、`StatusPill`、`ErrorBanner`、`EmptyStateView`；新增 `HermesPluginRow` |
| P1-10 | **定时任务** `HermesAutomationsView` | 查看/新建/编辑/暂停/恢复/立即运行/删除定时任务 | 设置；返回 | **假设** `HermesCapabilitiesService.cronJobs()`/`saveCronJob`/`pause`/`resume`/`trigger`/`delete`；当前 core 无 | 请/网/服：加载/操作错误；生/工/后：显示任务状态（启用/暂停）但不冒充当前会话生成 | `HermesAutomationsView` + `HermesAutomationRow` + `HermesAutomationEditor`；`Settings/HermesAutomationsView.swift` | 复用 `SectionTitle`、`StatusPill`、`ErrorBanner`、`EmptyStateView`、`KeyValueRow`；新增 `HermesAutomationRow`、`HermesAutomationEditor` |
| P1-11（可选） | **记忆 / 服务商 / API 密钥 / 配置文件** | 只读/编辑能力目录；依赖 core 未实现 | 设置；返回 | 假设 `HermesCapabilitiesService`；`settings.memory`/`providers`/`apiKeys`/`configFile` keys 已预留 | 同 P1-7 | 独立小页面，首版可只读/空态 | 复用 `SectionTitle`、`KeyValueRow`、`EmptyStateView`；新增少量行组件 |

## 5. P2 页面（语音 / 附件 / 通知 / 实时活动）

| ID | 页面 | 目的 | 入口 / 出口 | 数据来源 | 六态呈现 | 视图拆分/文件 | DS 复用/新增 |
|---|---|---|---|---|---|---|---|
| P2-1 | **语音** `HermesVoiceView` | 语音设置、实时语音、语音消息、听写入口 | 会话 composer 麦克风/设置 → 语音；返回 | **假设** `HermesVoiceService`（host relay `/api/audio/*`、Live voice session/release）；当前 core 无；`AVAudioSession`/麦克风权限 | 请：连接/录音/转写/播放；网/服：连接失败；生：实时语音思考态（若服务端提供）；工/后：不显示 | `HermesVoiceView` + `HermesVoiceBar` + `HermesVoiceSettingsView`；`Voice/*` | 复用 `StatusPill`、`ErrorBanner`、`EmptyStateView`、`SectionTitle`；新增 `HermesVoiceBar`、`HermesVoiceWaveform`（可用系统 `ProgressView`/波形，不伪造电平） |
| P2-2 | **附件与分享** `HermesAttachmentsView` / `HermesAttachmentPicker` | 选择/拍照/文件/粘贴；上传、预览、下载、分享 | 会话 composer “+” → picker；消息附件 → 预览；设置 → 附件 | **假设** `HermesAttachmentService`（canonical `attachments` path/mime；上传/下载）；当前 core 无上传 API；`CanonicalAttachment` 已有 | 请：上传中/失败/取消；网/服：上传失败；其他不显示 | `HermesAttachmentPicker` + `HermesAttachmentPreview` + `HermesAttachmentChip`；`Attachments/*` | 复用 `ErrorBanner`、`LoadingRow`、`CopyButton`；新增 `HermesAttachmentChip`、`HermesAttachmentPreview`（不复用旧 `AttachmentPreviewSheet`，它耦合 `AppModel`） |
| P2-3 | **通知设置** `HermesNotificationsView` | 通知权限/配对/类别/来源/测试 | 设置 → 通知；返回 | **假设** `HermesNotificationService`（APNs/connector/pairing/偏好）；当前 core 无；`UNUserNotificationCenter` 权限 | 请：配对/测试中；网/服：配对/测试失败；其他不显示 | `HermesNotificationsView` + `HermesNotificationCategoryRow`；`Notifications/*` | 复用 `SectionTitle`、`StatusPill`、`ErrorBanner`、`EmptyStateView`；新增 `HermesNotificationCategoryRow`、`HermesNotificationSourcePicker` |
| P2-4 | **实时活动设置** `HermesLiveActivitySettingsView` | 启用/关闭 Live Activity；说明显示内容/隐私 | 设置 → 实时活动；返回 | **假设** `HermesLiveActivityService`（ActivityKit；只传 counts/times/keyed ids）；当前 core 无；设备支持检查 | 请：启用/关闭；网/服：不显示；其他不显示 | `HermesLiveActivitySettingsView`；`Notifications/HermesLiveActivitySettingsView.swift` | 复用 `SectionTitle`、`StatusPill`、`ErrorBanner`；新增 `HermesLiveActivitySettingsView` |
| P2-5（待确认） | **设备访问** `HermesDeviceAccessView` | Calendar/Reminders/Health/Contacts/location/alarms/timers 授权 | 设置 → 设备访问；返回 | M1 文档冲突（FAQ 说未启用，Tools 说 16 工具）；**先不排 UI**；若启用再接 `HermesDeviceAccessService` | 权限/授权；其他不显示 | 暂缓；先解决 M1 Q0-4 | 暂缓 |

## 6. 页面与核心 API 的边界

- **P0 只用现有 core API**：`HermesClient` + `SessionStore`/`SessionCatalog`/`MessageStore`/`InteractionStore`/`SessionEventGate`。`HermesClient` 的 `refreshSessions`、`searchSessions`、`createSession`、`resumeSession`、`switchSession`、`loadTranscript`、`send`、`retrySubmit`、`stop`、`steer`、`redirect`、`cancelQueued`、`answerApproval`、`answerClarify`、`cancelInteraction`、`expireInteractions`、`mutateSession` 已存在（`Events/HermesClient+Actions.swift`）。
- **P0 缺口/假设**：
  1. **消息/交互/会话 store 变更流**：core 只有 `events()`/`statusStream()`，没有 `messageStore.changes()`；`HermesWorkspaceModel` 需要在事件到达后 `await` 读取 store 并发布（或建议 core 增加 `changeStream()`）。**假设** `HermesClient.events()` 足以触发刷新；每事件 30ms 合并。
  2. **编辑重发/rewind**：core 没有 `rewind` 辅助方法；`mutateSession(operation:"rewind", payload:["target_message_id":...])` 可按 M2 协议调用。**假设**服务端支持 `session.mutate` 的 `rewind`；若失败显示 `chat.editResend.unsupported`。
  3. **网络状态**：core 不启动 `NWPathMonitor`；UI 模型监听并调用 `client.setNetworkStatus`。**假设** `NetworkStatus` 由 UI 驱动。
  4. **交互过期**：core 不自动启动过期定时器；UI 模型在有待处理交互时每秒调用 `client.expireInteractions()`。**假设** 这只标记 `timedOut`，不自动回答。
  5. **多服务器/智能体**：core 单 `serverURL`，无服务器注册表/智能体列表 API；P1 页面需 `HermesServerRegistry`/`HermesProfileCatalog`（或从 `runtime.describe` + 会话 profile 推导）。P0 只显示当前服务器/默认智能体。
  6. **模型/Skills/MCP/插件/定时任务/语音/附件/通知/实时活动**：core 无对应 API；P1/P2 页面依赖 `HermesCapabilitiesService`/`HermesVoiceService`/`HermesAttachmentService`/`HermesNotificationService`/`HermesLiveActivityService`（见 `06-handoff.md`）。
- **数据来源优先级**：UI 只读 core store/客户端快照；不复制一份消息/会话状态。UI 本地状态只允许：草稿、搜索文本、展开的工具/思考、滚动位置、当前 sheet、焦点。
- **服务器/智能体切换的 P0 降级**：根 chip 只显示当前服务器 host + `HermesConnectionState`；点击打开 `HermesDiagnosticsView`（P1）或 P1 切换页；没有注册表时不要显示假“添加服务器”成功。

## 7. 空/错/加载状态矩阵

| 页面 | 空态 | 加载态 | 错误态 |
|---|---|---|---|
| 会话列表 | 无会话 → `sessions.empty.*` + 新建；无搜索结果 → `sessions.search.noResults` | `loading.sessions` | `sessions.loadFailed` + 重试 `refreshSessions` |
| 对话 | 无消息 → `chat.empty.*`；离线 → `chat.empty.offline` | `loading.messages`；加载更早 → `chat.loadingOlder` | `chat.loadFailed` + 重试 `loadTranscript`；发送失败 → 消息级重试 |
| 工具时间线 | 无工具 → 不显示区块（或 `tool.timeline.empty`） | 工具运行中由 `ToolCallState` 驱动，不用全局 loading | 工具失败行 + `tool.failed.note` + “让智能体重试” |
| 审批/追问 | 无 → 不显示 | 提交中 → `approval.submitting`/`clarify.submitting` | `approval.failed`/`clarify.failed` + 重试；超时/已处理状态 |
| 诊断 | 无数据 → `diagnostics.noData` | `loading.diagnostics` | `diagnostics.loadFailed` + 重试 `diagnostics()` |
| 模型/Skills/MCP/插件/定时 | 各自 `empty.*`/`*.empty` | 各自 `loading.*` | 各自 `*loadFailed` + 重试；能力未实现 → `capability.unavailable.*` |
| 通知/实时活动 | `empty.notifications.*` | `loading.notifications` | 权限/配对/测试失败 |
| 语音/附件 | 各自空态 | 连接/录音/上传/转写状态 | 失败 + 重试/取消 |

## 8. 页面清单小结

- **P0**：6 个页面/组件（会话列表、对话、工具时间线、审批/追问卡、连接横幅、空/错/加载状态）。
- **P1**：10 个主页面 + 1 组可选设置子页（搜索、会话管理、服务器/智能体切换、连接诊断、设置、模型、Skills、MCP、插件、定时任务；可选记忆/服务商/API 密钥/配置文件）。
- **P2**：4 个主页面 + 1 个待确认（语音、附件、通知、实时活动；Device Access 暂缓）。
