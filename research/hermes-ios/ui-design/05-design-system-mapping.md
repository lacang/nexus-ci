# 05 · 设计系统映射：NexusCore 现有组件 → NexusHermesKitUI

- 目标：复用现有天枢设计语言与公共组件，避免复制官方 Hermes 品牌资产（logo/图标/截图/文案），也避免把旧 `AppModel` 耦合带进新 UI。
- 证据：`ios/NexusCore/Sources/NexusCore/DesignSystem.swift`（490 行）、`SharedViews.swift`（666 行）、`ChatView.swift`（旧 `HermesChatView` 596-898）、`DotView.swift`、`Models.swift`、`APIClient.swift`。

## 1. 现有公共组件盘点与决策

| 组件 | 位置 | 现状/签名 | 决策 | 说明 |
|---|---|---|---|---|
| `Color` tokens（`nexusBackground` 等） | `DesignSystem.swift:54-85` | public static；动态浅/深色；`nexusAgent(_:)` | **复用** | 全部新 UI 用现有 token；不新增品牌色；Hermes 身份用 `nexusAgentHermes` |
| `NexusTone` | `:88-118` | public；neutral/accent/success/warning/danger/info；`status(_:)` 按字符串 | **复用 + 类型化映射** | 新 UI 用 `HermesStatusTone` 从 `TurnState`/`ToolPhase`/`HermesConnectionState` 显式映射，不依赖 `status(_:)` 的字符串猜 |
| `NexusSpace` | `:120-128` | 2/4/8/12/16/24/32 | **复用** | 新 UI 不新增 spacing token；`HermesMetrics` 仅放布局常量（max height 等） |
| `NexusRadius` | `:130-134` | 8/12/16 | **复用** | 气泡/卡片用 `md`/`lg`；胶囊用 `Capsule()` |
| `NexusFont` | `:136-148` | 系统字体 text styles + mono + numeric | **复用** | 支持 Dynamic Type；代码/工具用 `monoSmall`；不引入品牌字体 |
| `Haptics` | `:151-170` | impact/success/warning | **复用** | 发送/审批/错误反馈；不滥用 |
| `StatusPill` | `:173-188` | `text` + `tone`；caption2 capsule | **复用** | 新 UI 通过 `HermesStatusPill` 传本地化 text + 显式 tone；不直接塞英文/状态字符串 |
| `ErrorBanner` | `:190-209` | `message` + `retry`；**重试标题硬编码“重试”** | **复用结构，扩展参数** | 加 `retryTitle`（默认保持现有“重试”兼容），新 UI 传 `L10n.string("common.retry")`；或用 `HermesErrorBanner` 包装；不要新写一套颜色 |
| `LoadingRow` | `:211-222` | `text` 默认“加载中…” | **复用** | 新 UI 传 `loading.*` key；不显示假进度 |
| `EmptyStateView` | `:224-245` | title/icon/description；iOS 17 用 `ContentUnavailableView`，iOS 16 fallback | **复用** | 新 UI 传 `sessions.empty.*`/`chat.empty.*` 等 key；图标用 SF Symbols |
| `KeyValueRow` | `:247-267` | label/value；**缺失显示“未获取到”** | **复用，扩展参数** | 加 `missingText`（默认保持“未获取到”兼容）；诊断页传 `common.notAvailable`/`common.unknown`；不把英文/空串当缺失 |
| `CopyButton` | `:269-282` | text/label（默认“复制”）；`NexusPlatform.copy` | **复用** | 新 UI 传 `label: L10n.string("common.copy")`；复制后显示 `common.copied`（用 toast/临时文案） |
| `CopyablePathRow` | `:284-304` | label/path + CopyButton | **复用** | 诊断页/工具路径；路径动态不翻译；复制 label 本地化 |
| `SectionTitle` | `:306-319` | title/trailing | **复用** | 设置/诊断/工具分组 |
| `RowChevron` | `:321-326` | chevron | **复用** | 设置行 |
| `MarkdownText` | `:329-372` | 仅 prose + fenced code；`AttributedString(markdown:)`；**代码标签/复制硬编码** | **P0 复用；P1 扩展/新建** | 支持基础 Markdown/代码/复制；**不支持表格/链接卡片/图片**。P0 用 `MarkdownText`；P1 做 `HermesMarkdownText`（表格/链接/图片/任务列表）或扩展 `MarkdownText`（加 `codeLabel`/`copyLabel` 参数）。不要承诺表格在 P0 |
| `ChatMessageBubble` | `:375-438` | 参数是 **NexusCore 旧 `ChatMessage`**（`Models.swift:182-197`）；含 `已中断`/`复制`/`附件` 硬编码 | **不复用** | 新 core 的 `ChatMessage` 是 `NexusHermesKit.ChatMessage`（`MessageModels.swift:83-151`），字段不同（`status`/`toolCalls`/`reasoning`/`submissionID`）。新写 `HermesMessageRow`/`HermesStreamingBubble`，只复用视觉 token |
| `StreamingBubble` | `:440-461` | text/status；旧模型/硬编码 | **不复用** | 新 `HermesStreamingBubble` 由 `ChatMessage.status`/`TurnState` 驱动；不显示无依据 spinner |
| `nexusImageFromData` | `:463-470` | Data→Image | **可复用** | 附件缩略图；P2 |
| `NexusListRow` | `:473-479` | 通用行 padding | **复用** | 设置/会话行 |
| `InlineMessage` | `:481-489` | text/tone | **复用** | 表单/设置内联提示；本地化 text |
| `UnlockSheet` | `SharedViews.swift:35-92` | **internal**；`@ObservedObject AppModel`；口令解锁 | **不复用** | 耦合旧 AppModel/敏感操作；新 Hermes 审批/追问不是这个；P2 secret 输入另做 `HermesSecretInputSheet`（若 core 支持） |
| `AttachmentPreviewSheet` | `SharedViews.swift:95-...` | **internal**；`AppModel` + `SelectedAttachment` | **不复用** | 耦合旧模型；P2 新建 `HermesAttachmentPreview`（入参 `CanonicalAttachment`/本地文件 URL）；不直接公开旧 sheet |
| `DeliverablePreviewSheet` | `SharedViews.swift:199-...` | internal；旧 `SelectedDeliverable` | **不复用** | 旧交付物模型；新 UI 的 artifacts/附件另做 |
| `NotificationDetailView` | `SharedViews.swift:333-...` | internal；旧通知模型 | **不复用** | 旧 App 通知；新通知页独立 |
| `TargetResolverView` | `SharedViews.swift:264-...` | internal；旧目标解析 | **不复用** | 旧 App 导航/目标；新 Hermes 路由独立 |
| `FileBrowserView`/`FileContentView` | `SharedViews.swift:418/636` | internal；旧 App 文件浏览 | **P2 可选复用** | 若附件预览需要文件浏览，先解耦 `AppModel` 或重写；P0 不用 |

**结论**：P0 复用 `DesignSystem` 的 token + `StatusPill`/`ErrorBanner`/`LoadingRow`/`EmptyStateView`/`SectionTitle`/`MarkdownText`/`InlineMessage`/`CopyButton`；新写消息/工具/审批/追问/队列/连接横幅/诊断/设置行。`SharedViews` 的 `UnlockSheet`/`AttachmentPreviewSheet` 等不直接复用（internal + AppModel 耦合）。

## 2. 可见性与迁移建议

### 2.1 P0（最小改动）

- `NexusHermesKitUI` 依赖 `NexusHermesKit`；**若不想新增设计系统包**，P0 可临时依赖 `NexusCore`，但只使用 `DesignSystem.swift` 的 public 符号，**禁止**使用 `AppModel`/旧 `ChatMessage`/`APIClient`。这是临时方案，需在 PR 标注。
- 为复用组件加**向后兼容参数**（不改现有默认行为）：
  - `ErrorBanner.init(_ message: String, retryTitle: String = "重试", retry: (() -> Void)? = nil)`
  - `KeyValueRow.init(_ label: String, _ value: String?, missingIfEmpty: Bool = true, missingText: String = "未获取到")`
  - `MarkdownText.init(_ text: String, codeLabel: String = "代码", copyLabel: String = "复制")`（若 P0 需要）
- `StatusPill`/`EmptyStateView`/`LoadingRow`/`InlineMessage`/`SectionTitle` 已有 text 参数，无需改；新 UI 传 key 文案。
- **不要**把 `SharedViews` 直接改 `public`：它们依赖 `AppModel`/旧 `Models`；先解耦成纯 View + closures/Value 模型，再考虑提升。P0 不迁移。

### 2.2 P1（推荐重构）

- 抽 `NexusDesignSystem` target/package：
  - 移动 `Color` tokens、`NexusTone`、`NexusSpace`、`NexusRadius`、`NexusFont`、`Haptics`、`StatusPill`、`ErrorBanner`、`LoadingRow`、`EmptyStateView`、`KeyValueRow`、`CopyButton`、`CopyablePathRow`、`SectionTitle`、`RowChevron`、`MarkdownText`、`NexusListRow`、`InlineMessage`、`NexusPlatform.copy`（或 `Clipboard` 抽象）到 `NexusDesignSystem`。
  - 保留 `ChatMessageBubble`/`StreamingBubble`/`nexusImageFromData` 在 `NexusCore`（旧模型）；或等新消息组件稳定后删除旧 Hermes 视图。
  - `NexusCore` 与 `NexusHermesKitUI` 都依赖 `NexusDesignSystem`；`NexusCore` 可 `@_exported import NexusDesignSystem` 保持现有调用点编译；避免 UI→NexusCore 依赖。
- `SharedViews` 的 `UnlockSheet`/`AttachmentPreviewSheet` 若需复用：拆成 `UnlockView(model: closures)`/`AttachmentPreviewView(item: loader:...)`，去掉 `AppModel` 依赖；再 `public`。否则保持 internal，P2 新写。

### 2.3 迁移风险

- `DesignSystem.swift` 里的 `ChatMessageBubble`/`StreamingBubble` 引用旧 `ChatMessage`/`AttachmentItem`/`nexusClock`；移动 token 时必须拆分，不能整文件搬。
- `CopyButton` 依赖 `NexusPlatform.copy`（`APIClient.swift:235`）；移动设计系统时需一起搬或抽象 `Clipboard`。
- `EmptyStateView` 在 iOS 17 用 `ContentUnavailableView`，iOS 16 fallback；新 UI 不直接调用 `ContentUnavailableView`，保持 iOS 16 兼容。
- `NexusTone.status(_:)` 是字符串启发式；新 UI 不要用它判断六态；用 `HermesStatusTone` 显式映射。
- 现有 `NexusCore` 是 app 业务包；`NexusHermesKitUI` 长期不应依赖它（避免 UI 依赖 `AppModel`/旧 Hermes/网络层）。P0 临时依赖必须可移除。

## 3. 设计 token 使用规范

### 3.1 颜色

| 用途 | Token | 说明 |
|---|---|---|
| 页面背景 | `Color.nexusBackground` | 根/会话背景 |
| 卡片/输入框 | `Color.nexusSurface` / `nexusSurfaceElevated` | composer/卡片/设置行 |
| 分隔/描边 | `Color.nexusSeparator` | 细分隔线；`opacity(0.5)` 用于卡片描边 |
| 主/次/三级文字 | `nexusTextPrimary` / `Secondary` / `Tertiary` | 正文/说明/时间 |
| 主操作 | `nexusAccent` | 发送/链接/选中 |
| 成功/警告/危险/信息 | `nexusSuccess` / `nexusWarning` / `nexusDanger` / `nexusInfo` | 状态/错误/审批/后台 |
| 代码/工具详情 | `nexusCodeBackground` | 代码块/工具 args/result 背景 |
| Hermes 身份 | `nexusAgentHermes` | 头像/品牌点/身份 chip；不复制官方品牌色 |
| 分组填充 | `nexusGroupedFill` | 次要按钮/标签/工具参数背景 |

- 状态不能只靠颜色：必须同时有文字（`StatusPill`）或图标；错误 banner 用 `nexusDanger` + 文案。
- 审批/追问卡：警告色用于“等待/超时”，危险色用于“拒绝/失败”，成功色用于“已允许”；不要用绿色表示“等待”。
- 后台任务：用 `nexusInfo`/`nexusTextSecondary`，不要与“生成中”同色同文案。

### 3.2 间距/圆角/字体

- 间距：`xxs=2`、`xs=4`、`sm=8`、`md=12`、`lg=16`、`xl=24`、`xxl=32`。页面水平 `md`/`lg`；卡片内 `md`；行间 `sm`。
- 圆角：`sm=8`（标签/附件 chip）、`md=12`（卡片/代码/工具）、`lg=16`（气泡/大卡）；胶囊用 `Capsule()`。
- 字体：页面标题 `largeTitle`/`title`；区块 `headline`；正文 `body`；辅助 `footnote`/`caption`/`caption2`；代码/工具 `monoSmall`；数字 `numeric`。全部使用 `NexusFont`，支持 Dynamic Type。
- 新 UI 局部常量（`HermesMetrics`，不污染 `NexusSpace`）：
  - `composerMinHeight=44`、`composerMaxHeight=160`
  - `bubbleMaxWidth`：`min(320, availableWidth * 0.82)`（iPhone 竖屏）
  - `scrollBottomThreshold=80`
  - `timelineIndent=16`、`toolDetailMaxHeight=240`
  - `sessionRowMinHeight=64`
  - `approvalCountdownInterval=1`
  - `attachmentPreviewMaxHeight=240`
- 不要使用官方 Hermes 字体/logo/截图；SF Symbols 用系统名（`bubble.left.and.bubble.right`、`wrench.and.screwdriver`、`checkmark.shield`、`exclamationmark.triangle`、`antenna.radiowaves.left.and.right`、`waveform` 等）。

## 4. 新组件清单（`NexusHermesKitUI`）

| 组件 | 用途 | 关键输入 | 依赖 token/组件 |
|---|---|---|---|
| `HermesConnectionBanner` | 网/服/认证/重连横幅 | `HermesConnectionBannerState` | `ErrorBanner` 结构、`StatusPill`、`NexusTone` |
| `HermesServerAgentChip` | 当前服务器/智能体/连接状态 | server host、agent name、`HermesConnectionState` | `StatusPill`、`NexusSpace` |
| `HermesPendingBanner` | 待审批/待回答计数 | counts | `StatusPill`、`NexusTone.warning` |
| `HermesSessionRow` | 会话行 | `SessionSummary`、running、needsYou、pendingCount、background | `NexusListRow`、`StatusPill` |
| `HermesMessageRow` | 消息行 | `ChatMessage`、actions | `MarkdownText`、`NexusTone`、`Haptics` |
| `HermesStreamingBubble` | 流式/生成状态 | `ChatMessage`/`TurnState` | `MarkdownText`、`ProgressView`（仅运行中） |
| `HermesToolTimelineView`/`HermesToolRow` | 工具时间线 | `[ToolCallState]` | `SectionTitle`、`StatusPill`、`CopyButton`、`InlineMessage` |
| `HermesComposerView` | 输入/发送/停止/引导 | draft、turn state、busy mode | `NexusFont`、`NexusSpace`、`Haptics` |
| `HermesQueuePanel` | 排队消息 | queued entries | `StatusPill`、`NexusTone` |
| `HermesApprovalCard` | 审批 | `PendingInteraction`/`ApprovalRequest` | `StatusPill`、`ErrorBanner`、`CopyButton` |
| `HermesClarifyCard` | 追问 | `PendingInteraction`/`ClarifyRequest` | `StatusPill`、`ErrorBanner` |
| `HermesDiagnosticsView` | 六态诊断 | `HermesDiagnostics` | `SectionTitle`、`KeyValueRow`、`StatusPill`、`CopyButton` |
| `HermesSettingsRow` | 设置行 | title/subtitle/status/chevron | `NexusListRow`、`RowChevron`、`StatusPill` |
| `HermesModelRow`/`HermesReasoningPicker` | 模型/推理 | model catalog | `SectionTitle`、`StatusPill` |
| `HermesSkillRow`/`HermesMCPRow`/`HermesPluginRow`/`HermesAutomationRow` | 能力列表 | service models | `NexusListRow`、`StatusPill` |
| `HermesAttachmentChip`/`HermesAttachmentPreview` | 附件 | `CanonicalAttachment`/URL | `NexusSpace`、`CopyButton` |
| `HermesVoiceBar` | 语音状态/控制 | voice state | `StatusPill`、`NexusTone` |
| `HermesNotificationCategoryRow` | 通知类别 | bool binding | `NexusListRow` |
| `HermesLiveActivitySettingsView` | 实时活动设置 | bool/支持状态 | `SectionTitle`、`StatusPill` |

## 5. 禁止事项

- 不复制官方 Hermes App 的 logo、App 图标、截图、插画、品牌色/字体资产；不使用官方截图作为 App 内空态/引导图。
- 不在新 UI 中复用旧 `ChatMessageBubble`/`StreamingBubble`（模型不匹配、硬编码中文、无工具/状态）。
- 不把 `UnlockSheet`/`AttachmentPreviewSheet` 直接改 public 复用（耦合 `AppModel`/旧模型）；需要先解耦。
- 不把官方 Desktop/Web 的 `zh.ts` 直接搬进 String Catalog（函数/模板/术语混用）；按 `04-copy-keys` 的 739 个 key 与 M1-03 术语为准。
- 不新增品牌色/字体；只用现有 `Nexus` token；需要新语义时优先 `NexusTone` 映射，不新增 Color 常量。
