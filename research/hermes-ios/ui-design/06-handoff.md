# 06 · 交接：优先级、API 依赖、实施顺序与风险

- 目标：让 UI worker 在不猜 API 的前提下开工；让 M3/core worker 知道需要补什么；让 M4 知道验收边界。
- 依据：`NexusHermesKit` 当前工作树（core batch2 已提交 `acdf83d`：Events/Sessions/Messages）公共 API；`NexusCore` 现有设计系统；M1/M2 审计。

## 1. 优先级与范围

| 优先级 | 范围 | 交付页面/组件 | 依赖状态 |
|---|---|---|---|
| **P0** | 核心对话闭环 | 会话列表/新建/打开、对话页、消息行/流式、工具时间线、审批/追问卡、composer/Stop/引导/排队、连接横幅、空/错/加载、键盘/滚动、防重复/防假进度 | 主要用现有 core API；有 4 个缺口/假设（见 §2） |
| **P1** | 会话管理/能力/设置 | 搜索、会话管理、服务器/智能体切换、连接诊断、设置、模型、Skills、MCP、插件、定时任务、可选记忆/服务商/API 密钥/配置文件 | 搜索/管理/诊断用现有 core；能力页需新 service API；服务器/智能体需新 registry/profile API |
| **P2** | 语音/附件/通知/实时活动 | 语音（Live voice/语音消息/听写）、附件（选择/上传/预览/分享）、通知设置、实时活动设置 | 全部需新 service API；Device Access 暂缓（M1 冲突未解） |

**P0 不阻塞于 P1/P2**：P1/P2 页面在 API 未就绪时显示 `capability.unavailable.*` 或隐藏入口；不要假数据/假成功。

## 2. P0 依赖清单（现有 core API / 缺口）

### 2.1 已存在、可直接用

| 能力 | API / 类型 | 证据 |
|---|---|---|
| 连接/状态 | `HermesClient.connect/disconnect/reconnectNow/status/statusStream/connectionStateStream/diagnostics/setNetworkStatus`；`HermesStatusSnapshot`/`HermesDiagnostics` | `Events/HermesClient.swift:128-327`；`Events/HermesStatus.swift:1-120` |
| 会话 | `refreshSessions/searchSessions/createSession/resumeSession/switchSession/loadTranscript/mutateSession/renameSession/archiveSession/deleteSession`；`SessionSummary`/`SessionRuntime`/`SessionListPage`/`TranscriptPage` | `Events/HermesClient+Actions.swift:1-330`；`Sessions/SessionModels.swift` |
| 消息/发送 | `send/retrySubmit/stop/steer/redirect/cancelQueued`；`MessageStore.messages/turnState/statusText/backgroundCompletions/backgroundTaskIDs`；`ChatMessage`/`ToolCallState`/`MessageLifecycle`/`TurnState` | `HermesClient+Actions.swift:333-543`；`Messages/MessageModels.swift`；`Messages/MessageStore.swift` |
| 审批/追问 | `answerApproval/answerClarify/cancelInteraction/expireInteractions`；`InteractionStore.pending/all`；`PendingInteraction`/`ApprovalRequest`/`ClarifyRequest` | `HermesClient+Actions.swift:545-705`；`Events/InteractionStore.swift`；`Protocol/ServerRequests.swift` |
| 事件 | `HermesClient.events()`；`MessageStore.apply`/`SessionStore.apply` 已由 client 调用；`eventGate` | `HermesClient.swift:163-171`、`:580-678` |
| 状态六类 | `HermesStatusSnapshot`（connection/network/server/inFlightRequests/modelGeneration/toolExecution/backgroundTasks） | `HermesStatus.swift:28-90`；`HermesClient.swift:246-291` |

### 2.2 P0 缺口/假设（需要 UI 侧适配或 core 补）

| 缺口 | 影响 | 当前可用替代 | 建议 |
|---|---|---|---|
| **编辑重发 / rewind** | P0-14 无法完整 | `mutateSession(operation:"rewind", payload:["target_message_id":...])`（协议支持；core 无辅助方法）；`ChatMessage.serverMessageID` 可能可作 row id | core 增加 `rewind(sessionID:targetMessageID:)` + 明确 rowId 字段；若来不及，P0 先不做编辑重发，移到 P1（但要在 UI 隐藏入口，不伪造） |
| **消息 store 变更流** | UI 需要知道何时刷新 | 订阅 `events()` 后 `await` 读 store（30ms 合并） | 可选：core 加 `storeChanges()` AsyncStream；P0 用 events 刷新即可 |
| **交互状态流/过期** | 卡超时/多端处理 | `pending()` + `expireInteractions()` 1s ticker；`answerApproval` 返回 conflict/already_resolved | UI 模型 ticker；core 已有 `expireInteractions`；不要自动回答 |
| **网络状态** | `NetworkStatus` 可能一直 unknown | UI `NWPathMonitor` 调 `client.setNetworkStatus` | core 可内置 monitor；P0 UI 侧接 |
| **认证过期识别** | `HermesConnectionState.failed` 无明确 auth 分类 | `lastError`/`NexusHermesError` 映射；现有 App 登录流程 | core 增加 auth 状态/错误码；UI 先按 error.auth.expired 映射 |
| **`prompt.resume_queue` / `prompt.steer_queued` / `prompt.replace_queued`** | 队列恢复/引导排队项 | core 只有 `cancelQueued`；`steer`/`redirect`；无 resume queue | P0 不显示“继续发送”按钮；P1/P2 等 core 补；不要伪造 |
| **`session.create` source** | 服务端 `source=mobile` 可能拒绝 | core 用 `source:"gui"`（`HermesClient+Actions.swift:113-118`） | 保持 `gui`；M3 与服务端确认 mobile source；不要自行改 |
| **多服务器/智能体** | P1 切换页 | 当前 `serverURL` 单值；`GatewayClient.runtimeDescribe` 有但 `HermesClient` 未公开封装，只给 profileID | P0 只显示当前；P1 依赖 `HermesServerRegistry`/`HermesProfileCatalog`（假设） |

## 3. P1/P2 依赖（新 service API 假设）

> 以下 API **当前 core 不存在**；UI worker 应按接口假设写 View + 协议，core 未实现时用 `capability.unavailable.*` 空态；不要用旧 `APIClient`/`AppModel` 私接。

```swift
// 建议新增（NexusHermesKit，非 UI）
public struct HermesServerProfile: Identifiable, Sendable { public let id: String; public var name: String; public var url: URL; public var status: HermesConnectionState }
public protocol HermesServerRegistry { func servers() async -> [HermesServerProfile]; func add/update/remove/select... }
public struct HermesAgentProfile: Identifiable, Sendable { public let id: String; public var name: String; public var isDefault: Bool }
public protocol HermesProfileCatalog { func profiles() async -> [HermesAgentProfile] }

public struct HermesModelOption: Identifiable, Sendable { public let id: String; public var name: String; public var provider: String; public var reasoningEfforts: [String] }
public protocol HermesCapabilitiesService {
    func modelCatalog(sessionID: String) async throws -> [HermesModelOption]
    func skills() async throws -> [HermesSkill]
    func setSkillEnabled(_ id: String, enabled: Bool) async throws
    func mcpServers() async throws -> [HermesMCPServer]
    func saveMCPServer(_ server: HermesMCPServer) async throws
    func testMCPServer(_ name: String) async throws -> HermesMCPTestResult
    func plugins() async throws -> [HermesPlugin]
    func setPluginEnabled(_ id: String, enabled: Bool) async throws
    func cronJobs() async throws -> [HermesCronJob]
    func saveCronJob(_ job: HermesCronJob) async throws
    func pause/resume/trigger/deleteCronJob(_ id: String) async throws
    // optional: memory/providers/apiKeys/config
}

public protocol HermesVoiceService { ... liveVoiceStart/End, transcribe, speak, dictation ... }
public protocol HermesAttachmentService { ... upload, download, preview, share ... }
public protocol HermesNotificationService { ... authorization, pair, categories, sendTest, liveActivity ... }
public protocol HermesLiveActivityService { var isSupported: Bool { get }; func start/stop(...) }
```

| P1/P2 页面 | 需要 API | 现状 | 页面空态/降级 |
|---|---|---|---|
| 服务器/智能体切换 | `HermesServerRegistry`、`HermesProfileCatalog`、`HermesClient` 多实例/切换 | 缺失；当前单 `serverURL` | 只显示当前服务器/默认智能体 + `capability.unavailable`；不显示假列表 |
| 模型选择 | `modelCatalog`、`setSessionModel`/`setSessionReasoning`（后者已有） | 只有 set，没有 catalog | 当前模型 + `models.unavailable`；不假列表 |
| Skills | `skills/setSkillEnabled/install/uninstall` | 缺失 | `capability.unavailable` |
| MCP | `mcpServers/save/test/enable/delete` | 缺失 | `capability.unavailable` |
| 插件 | `plugins/setPluginEnabled/update/install/remove` | 缺失 | `capability.unavailable` |
| 定时任务 | `cronJobs/save/pause/resume/trigger/delete` | 缺失 | `capability.unavailable` |
| 记忆/服务商/API 密钥/配置 | `memory/providers/apiKeys/config` | 缺失 | 可选；只读/空态 |
| 语音 | `HermesVoiceService`（host relay `/api/audio/*`） | 缺失 | `empty.voice`/`capability.unavailable` |
| 附件 | `HermesAttachmentService`（上传/预览/下载） | 缺失；`CanonicalAttachment` 已有 | `empty.attachments`；附件按钮隐藏/禁用 |
| 通知/实时活动 | `HermesNotificationService`/`HermesLiveActivityService`（APNs/配对/ActivityKit） | 缺失 | `empty.notifications`/`capability.unavailable` |
| Device Access | `HermesDeviceAccessService` | M1 FAQ/Tools 冲突 | 暂缓，不排 UI |

## 4. UI 实施顺序（建议 6 个 PR/批次）

1. **UI 包骨架**：`NexusHermesKitUI` target + `Localizable.xcstrings`（739 keys）+ `HermesWorkspaceModel`（连接/状态/刷新/错误映射）+ `HermesRootView`/`HermesWorkspaceView`；不改 `ChatRootView` 的旧视图，先预览。
2. **P0 会话列表 + 对话**：`HermesSessionsView`/`HermesSessionRow`/`HermesConversationView`/`HermesMessageRow`/`HermesComposerView`；发送/流式/停止/重连/空错加载；接入 `ChatRootView` 替换 `HermesChatView`。
3. **P0 工具/审批/追问/队列**：`HermesToolTimelineView`、`HermesApprovalCard`、`HermesClarifyCard`、`HermesQueuePanel`；审批超时/多端/重连；P0 验收。
4. **P1 管理**：搜索/会话管理/诊断/设置/服务器-智能体（先当前项）；模型/Skills/MCP/插件/定时任务（API 未就绪显示 `capability.unavailable`）。
5. **P1 能力补齐**：等 core 增加 `HermesCapabilitiesService`/registry/profile；接通真实数据；不要用旧 `APIClient` 绕过。
6. **P2**：语音/附件/通知/实时活动；等 core/service；Device Access 待 M1 冲突解决。

- **P0 验收门禁**：`03-acceptance-cases.md` P0 全部通过（至少 mock 事件/状态）；真机补键盘/滚动/审批超时/断线重连；文案 key 覆盖 P0。
- **P1 验收**：搜索/管理/诊断真实调用；能力页空态/错误/加载；不假数据。
- **P2 验收**：权限/失败/降级/隐私说明；真机麦克风/APNs/Live Activity。

## 5. 需要 core/M3 配合的改动（按优先级）

| 优先级 | 改动 | 原因 |
|---|---|---|
| P0 | `rewind`/edit-resend 辅助方法 + `rowId`/`serverMessageID` 语义明确 | P0-14；否则 UI 只能隐藏编辑重发 |
| P0 | 明确 `authExpired`/401 状态或错误码；`HermesClient` 与现有 App 登录衔接 | 连接横幅/重登 |
| P0 | 确认 `session.create` 的 `source`（`gui` vs `mobile`）；`reply_surface` 是否发 `mobile` | 服务端兼容；M2 已标待确认 |
| P0 | 可选：`storeChanges()` AsyncStream | 减少 UI 每事件读全量 store；P0 可先 events 刷新 |
| P1 | `HermesCapabilitiesService`（模型/Skills/MCP/插件/定时） | P1 页面 |
| P1 | `HermesServerRegistry`/`HermesProfileCatalog`/多 `HermesClient` | 服务器/智能体切换 |
| P1 | `prompt.resume_queue`/`prompt.steer_queued`/`prompt.replace_queued` 封装 | 队列完整操作；P0 暂不显示 |
| P1 | `ApprovalRequest` 补 `allow_permanent`/`smart_denied`/`why`/`effect`/`runs_on`；`ApprovalJob.index` | 审批卡完整字段；当前 UI 只能按 `choices` 显示 |
| P2 | `HermesVoiceService`/`HermesAttachmentService`/`HermesNotificationService`/`HermesLiveActivityService` | P2 |
| P2 | Device Access（先解决 M1 FAQ/Tools 冲突） | 暂缓 |

## 6. 风险与待确认

### 6.1 产品/架构决策
1. **根页面是会话列表还是继续上次会话？** 本规格用列表（支持新建/搜索/切换）；若产品希望进入 Hermes 直接回到上次会话，可在列表顶部加“继续上次会话”卡，不改变导航结构。
2. **是否新增第 6 个 Tab？** 本规格 P0 不新增；若新增，用 `HermesRootView` 独立 NavigationStack，但需重排现有 5 Tab。
3. **编辑重发是否 P0 必须？** 依赖 core rewind；若 core 未就绪，建议 P0 先隐藏，P1 再开，不伪造。
4. **通知内操作/Live Activity/Device Access** 是否在 P2 做？M1 有公开冲突/待确认；需要真机/账号/权限。
5. **多服务器/智能体**：当前 core 单 server；若产品要求 P0 多服务器，需先补 registry，否则 P0 只显示当前。
6. **服务端 `source=mobile` / `surface=mobile`**：需服务端确认；UI 不自行改。

### 6.2 技术风险
- **core batch2 已提交 `acdf83d`**：UI 开工按该 commit 写；后续 core 仍可能调整签名，需 pin/同步，避免并行改。
- **UI 依赖方向**：`NexusHermesKitUI` 不应依赖 `NexusCore`（除临时 P0 仅取 DesignSystem）。若临时依赖，P1 必须抽 `NexusDesignSystem` 去掉，否则 UI 会被旧 `AppModel`/旧 Hermes 拖住。
- **`DesignSystem.swift` 拆分**：`ChatMessageBubble`/`StreamingBubble` 依赖旧 `ChatMessage`/`AttachmentItem`/`nexusClock`，不能整文件搬；先拆 token/通用组件。
- **硬编码中文迁移**：`ErrorBanner`/`KeyValueRow`/`MarkdownText`/`CopyButton`/旧 `ChatView` 里仍有硬编码中文；新 UI 用 739 key，旧组件需加参数或新 wrapper，避免半汉化/旧中文混入。
- **无官方资产**：不复制官方 logo/截图/图标；现有 `nexusAgentHermes` 颜色可用，但不要把它当官方品牌色资产分发。
- **iOS 16 兼容**：不用 iOS 17 `@Observable`/`ContentUnavailableView`/`defaultScrollAnchor` 作为必需；`EmptyStateView` 已有 fallback；键盘/滚动用 iOS 16 API。
- **后台/网络**：iOS 挂起 socket；回前台必须 `reconnectNow`/刷新；不要假设后台常驻；`NWPathMonitor` 由 UI 接；不要因切后台取消 turn。
- **安全**：诊断复制/日志不得含 token/ticket/消息正文；审批/追问不自动回答；附件/语音走 host relay，不在设备存 provider key；不抓包。

### 6.3 待真机/待确认（与 M1/M2 一致）
- 移动端实际 `native_dial`/ticket/`client.hello` 支持；`session.create source`；`reply_surface`；认证过期/重登；通知内审批；Live Activity 内容；Device Access；语音/STT；分享扩展；SSH；中文 UI 资源现状。
- 这些不阻塞 UI 规格与 mock 验收；P0 用现有 core 行为，P1/P2 用 service 假设。

## 7. 交付验收（UI worker）

- [ ] `NexusHermesKitUI` 可编译（iOS 16），`Localizable.xcstrings` 覆盖 739 key；P0 页面无硬编码中文/英文 UI 文案（动态值除外）。
- [ ] P0 页面接入 `HermesClient`/stores；不依赖旧 `AppModel`/`APIClient`（临时 DesignSystem 依赖需标注）。
- [ ] `03-acceptance-cases.md` P0 用例通过（mock/单测）；P1 页面有真实/空态/错误三态；P2 有权限/失败/降级。
- [ ] 设计系统：复用 token；`StatusPill`/`ErrorBanner`/`EmptyStateView`/`LoadingRow`/`MarkdownText` 使用；新组件按 05；未复制官方资产。
- [ ] 无 token/ticket/消息正文进入日志/诊断复制；无假进度/假成功/重复消息。
