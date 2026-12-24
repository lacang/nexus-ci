# NexusHermesKitUI — M4 批次 1（P0 SwiftUI 界面、本地化与入口接入）

- 任务：`tsk_e9eaf1ccbd`；分支 `feat/hermeskit-ui`；基线 `acdf83d`（core batch2）。
- 范围：新增 `NexusHermesKitUI` target/product、P0 工作区、`zh-Hans` String Catalog、`ChatView` Hermes 入口替换；不改 core 的 `Protocol/Transport/Auth/Support/Sessions/Messages/Events/Capabilities/Automations/Attachments/Voice/Notifications`，不改 `.github/workflows`、`releases/*`、master。
- 最终代码提交：`ad6b830db3d9c18537aa67c1dd2e47282a3f8b34`（最终 CI 运行于该提交）；本文件随后的 docs 提交仅补记录。
- CI：`https://github.com/lacang/nexus/actions/runs/51660542238`（attempt 2，`workflow_dispatch`，ref=`feat/hermeskit-ui`，version=`0.7.0`，force=`true`）；结果见 §7。

## 1. 实现清单

### 1.1 包与本地化

- `ios/Modules/NexusHermesKit/Package.swift`：
  - 新增 product/target `NexusHermesKitUI`（iOS 16 / macOS 13，依赖 `NexusHermesKit`，**不依赖 `NexusCore`**）。
  - `resources: [.process("Resources")]`；`Tests/NexusHermesKitUITests`（Foundation-only，错误映射单测）。
  - `NexusHermesKit` core target 保持 Foundation-only；SwiftUI 文件全部 `#if canImport(SwiftUI)`，Linux `swift test` 仍可构建/运行 UI target 的 Foundation 部分。
- `Sources/NexusHermesKitUI/L10n.swift`：`L10n.string/format`（`Bundle.module`）、`HermesErrorPresenter`。
- `Resources/Localizable.xcstrings`：`sourceLanguage=zh-Hans`，**748 keys**，全部 key 有 `zh-Hans` `translated` 值；不写英文目标（`en` 预留，避免当前阶段英文回退）。
- `ios/project.yml`：`developmentLanguage: zh-Hans`、`knownRegions: [zh-Hans, en]`、`CFBundleDevelopmentRegion: zh-Hans`；app target 增加 `NexusHermesKitUI` product。
- `ios/NexusCore/Package.swift`：本地依赖 `../Modules/NexusHermesKit`，`NexusCore` target 依赖 `NexusHermesKitUI` product。

### 1.2 P0 工作区

- 根/入口：`HermesRootView`（独立 NavigationStack）、`HermesWorkspaceView`（嵌入 `ChatRootView` 外层 NavigationStack，不嵌套）。
- 会话列表：`HermesSessionsView`/`HermesSessionRow`；本地标题/预览/模型过滤；新建、打开、重命名、归档、删除、下拉刷新、待审批/待追问计数、连接横幅、空/加载/错误、真实重试。
- 对话：`HermesConversationView`；消息流（用户/助手/系统；状态、错误、复制、编辑重发、重试发送）、Markdown/围栏代码/管道表格、工具时间线、审批/追问卡、后台完成卡、加载更早、连接横幅、滚动到底按钮、键盘交互（`ScrollView` + `safeAreaInset` composer + `scrollDismissesKeyboard`）。
- 工具：`HermesToolTimelineView`/`HermesToolRow`；真实 `ToolCallState.phase`（generating/running/completed/failed）、args/result/error、`fraction` 才显示进度条、duration、复制、失败说明、失败后“让智能体重试”（发新消息，不重复执行原工具）。
- 审批/追问：`HermesApprovalCard`/`HermesClarifyCard`；canonical/legacy/replayed 共用 `PendingInteraction`；按 `choices` 渲染，不硬编码；reason 可选；过期倒计时；提交中/失败/已处理；`allow_once/session/always/deny/reject` 映射；未知 choice 原样显示。追问支持 `questions[]` 与单问题、choices/multiSelect/自由文本/跳过/取消；未知/已处理由 core 状态/错误处理。
- 六态：`HermesWorkspaceModel` 读取 `statusStream` 的 `HermesStatusSnapshot`；连接横幅只由网/服/认证/重连/降级驱动（网络离线优先）；生成/工具/后台分别由 `MessageStore`/`TurnState`/`ToolCallState`/`backgroundCompletions` 驱动；诊断页分块显示六态。
- composer：`HermesComposerView`；多行 `TextEditor`、不自动发送、发送/停止、引导/打断并重定向菜单、排队面板（`TurnState.queued` + `admissionID` 取消）、`chat.stop.hint`、连接断开时禁用发送/保留草稿。
- 防重复：乐观消息/重试复用 `clientMessageID`/`submissionID`，UI 不 append 本地副本；事件刷新 30ms 合并（`scheduleRefresh`）；消息/工具按 core 去重；不按时间伪造进度。
- 连接/凭据：`HermesConnectionSheet` 最小连接设置（服务器 URL + 访问令牌）；`AuthSession` + `KeychainCredentialStore` 保存；`HTTPClient` auth provider 用 bearer/session token；`HermesClient` 用 `authSession` + `preferWSTicket=true`。默认服务器来自 `AppModel.serverURL`，但**不复用旧 App 的 cookie**（旧 `/api/login` cookie 与 Gateway bearer/ticket 不是同一凭据）。
- 诊断：`HermesDiagnosticsView`；六态 + route/ready/replayEpoch/watermarks/pending/attached/lastError；复制诊断只输出脱敏摘要，不含 token/ticket/消息正文。
- 关于：`HermesAboutView`（版本/第三方客户端声明/隐私说明）。
- 入口：`ChatView.swift` 的 `case .hermes` 默认 `HermesWorkspaceView(defaultServerURL: model.serverURL)`；旧 `HermesChatView` 保留。
- 回滚：设置编译条件 `NEXUS_HERMES_UI_LEGACY`（Xcode `SWIFT_ACTIVE_COMPILATION_CONDITIONS` 或 `project.yml` 的 `SWIFT_ACTIVE_COMPILATION_CONDITIONS` 加该值）即可走旧 `HermesChatView`；未开启时新 UI。旧视图/旧 API 未删除。

### 1.3 设计系统

- 为满足“UI 不依赖 NexusCore”，`HermesTheme.swift` 镜像现有 `NexusCore.DesignSystem` token（颜色/间距/圆角/字体/触达）+ 本地 `HermesStatusPill`/`HermesErrorBanner`/`HermesEmptyState`/`HermesLoadingRow`/`HermesInlineMessage`/`HermesCopyButton`/`HermesMarkdownText`。
- **未复用** `NexusCore.ChatMessageBubble`/`StreamingBubble`（旧 `ChatMessage` 模型）和 `SharedViews` 的 `UnlockSheet`/`AttachmentPreviewSheet`（internal + `AppModel` 耦合）；与 `ui-design/05` 的决策一致。
- 后续应抽 `NexusDesignSystem` 并让 UI/Core 共同依赖；当前镜像 token 是 P0 的临时方案，变更时需同步 `NexusCore.DesignSystem`。

## 2. 本地化验证

- 生成来源：`/opt/data/nexus-hermeskit-research/ui-design/copy-keys.json`（748 keys，含新增 `servers.*`/`approval.path`/`status.tools.failed`/`common.code`/`tool.retry.prompt` 等实现所需 key）。
- 决策：沿用 `LOCALIZATION.md` 的 `sourceLanguage=zh-Hans` 直出中文；`en` 作为未来目标预留；当前 catalog 不写 `en`，避免未经审校的英文回退。`copy-keys.json` 的 `en` 仅作未来翻译参考。
- 术语：智能体/子智能体、会话/对话、审批/允许/拒绝、服务商、定时任务、实时语音/语音消息/听写/朗读、配对、实时活动/灵动岛/锁定屏幕；无“代理/提供方/聊天/审批-批准混用”。
- 动态内容（会话标题、模型/工具名、路径、消息正文、工具参数/结果、错误详情、日期）用 `Text(verbatim:)`/参数化格式化原样显示，不翻译。
- **检查器验证（临时根，仅 UI target）**：
  - 命令：复制 `tools/check_localization.py`、`docs/hermes-integration/zh-Hans-glossary.json` 到 `/tmp/ui-l10n-check`，将 `Sources/NexusHermesKitUI` 复制到临时 `ios/...` 下运行。
  - 结果：`OK localization check (source=zh-Hans, target=zh-Hans)`；`coverage total=748 translated=748 missing=0 exempt=0 percent=100.0%`；`hardcoded total=0 english=0 cjk=0 dynamic=0 other=0`。
- **全仓检查**：`FAIL`，仅 3 条既有英文硬编码（`NexusCore/Sources/NexusCore/ProvidersView.swift` 的 `Key：`、`Base URL`、`API Key`）；属旧 App 未迁移范围，按要求记录，留待全应用迁移；另有 446 条旧 App 中文硬编码 warning（不在本批范围）。
- 未加 `ios/App/Resources/InfoPlist.xcstrings`；现有 `NSFaceIDUsageDescription` 为中文，后续全应用迁移时补。未实现 Live Activity/Widget/Share/Intents/Notification Service 的独立 `.xcstrings`（P2 未做）。
- **未验证项**：真机/模拟器运行态、通知/权限弹窗、Live Activity、Siri/快捷指令、分享扩展；需 M5 真机。

## 3. 与规格的偏差/未完成

| 规格项 | 本批实现 | 说明/后续 |
|---|---|---|
| P0 会话搜索（服务端全文） | 仅本地标题/预览/模型过滤 | 服务端 `searchSessions` 未接 UI；P1 |
| P0 编辑重发 | 用 `session.mutate` + `operation:"rewind"` + `send` | core 无 `rewind` 辅助；仅在 `serverMessageID` 存在时显示；失败提示；未做本地即时撤回 |
| P0 队列“继续发送” | 不显示 | core 无 `prompt.resume_queue`；仅 queued 状态/取消有 admissionID 的项 |
| P0 审批 `include`/jobs 勾选 | 只读展示 jobs | `ApprovalRequest` 当前字段无 include index；不伪造 |
| P0 审批 `allow_permanent`/`smart_denied` | 按 `choices` 渲染 | 仅当 choices 含 `always` 才显示“始终允许” |
| 工具取消/awaitingApproval | 展示 running/failed/completed/generating | `ToolPhase` 无 cancelled；等待审批由审批卡表达 |
| Markdown 图片/LaTeX/Mermaid | 不支持 | 支持段落/粗体/链接/行内代码/围栏代码/管道表格；P1/P2 |
| 连接/登录 | 最小连接设置（URL + token，Keychain） | 未接旧 App cookie/OAuth/PKCE UI；需服务端/产品确认 token 来源；默认 URL 用 `AppModel.serverURL` |
| 服务器/智能体切换、模型/Skills/MCP/插件/定时/记忆 | 未做 | P1；无 service API；不显示假入口 |
| 语音/附件/通知/实时活动/Device Access | 未做 | P2/待确认；不显示假入口 |
| 会话固定（pin） | 未做 | 只有重命名/归档/删除；P1 |
| 设置页 | 仅关于/连接/诊断入口 | 无完整设置；P1 |
| 旧 App 本地化 | 未迁移 | 旧硬编码中文 warning 446 条；3 条既有英文错误；全应用迁移另做 |
| `en` 目标语言 | 预留 | catalog 仅 zh-Hans；未来加 en 需审校/检查器 |

## 4. 本地验证（真实执行）

- 命令：`source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`
- 结果：`Executed 107 tests, with 0 failures`（105 core + 2 UI `ErrorPresenterTests`），Swift 6.1.2 Linux x86_64；core 包未被破坏。
- `swift package dump-package` 对 `ios/NexusCore` 与 `ios/Modules/NexusHermesKit` 均通过。
- `swiftc -parse` 对全部 UI Swift 文件通过（Linux 无法 typecheck SwiftUI，最终以 macOS CI 为准）。
- 本地化检查：见 §2。
- 未在 Linux 编译 SwiftUI/NexusCore app；`NexusCore` 依赖 SwiftUI，macOS CI 是唯一真实编译门禁。

## 5. 回滚方式

1. 快速回滚（不改代码）：在 Xcode/构建设置加入 `SWIFT_ACTIVE_COMPILATION_CONDITIONS = NEXUS_HERMES_UI_LEGACY`，`case .hermes` 恢复 `HermesChatView(model:)`。
2. 完整回滚：回退本分支合并提交/还原 `ChatView.swift` 与 `NexusCore/Package.swift`、`project.yml` 的 UI product 接入；`NexusHermesKitUI` 是新增 target，不影响 core/旧 UI 编译。
3. 旧 `HermesChatView`/`AppModel+Chat` 未删除；回滚后仍走旧 `/api/agents/hermes` 路径。

## 6. 风险 / 待确认

- **编译风险**：UI 仅在 Linux 做 `swiftc -parse`；SwiftUI/`Network`/`Security` 逻辑需 macOS CI 实测；本文件 §7 记录真实结果。
- **认证衔接**：最小连接设置要求用户粘贴访问令牌；与旧 App 密码登录/Keychain cookie 未打通。若产品要求“登录一次通吃”，需 M3/服务端提供 gateway token 获取或复用 native OAuth；当前不伪造。
- **`source=mobile`/`reply_surface=mobile`**：core `session.create` 仍用 `source:"gui"`；未改 core；服务端确认后再切。
- **Token 输入/存储**：`KeychainCredentialStore` 保存 `Credentials`；连接 sheet 用 `SecureField`；日志/诊断不输出 token；未在文档/提交中写任何凭据值。
- **设计系统镜像**：`HermesTheme` 与 `NexusCore.DesignSystem` 双份 token，需后续抽共享包，避免漂移。
- **真机/语言**：未真机；未验证通知/语音/附件/实时活动/权限弹窗/中文布局在长文本/动态字号下的表现；需 M5。

## 7. CI

- 触发方式：`GH_TOKEN` 环境变量注入（不输出值），`gh api -X POST repos/lacang/nexus/actions/workflows/ios-unsigned-ipa.yml/dispatches -f ref=feat/hermeskit-ui -f 'inputs[version]=0.7.0' -f 'inputs[force]=true'`。
- **最终代码 run**：**https://github.com/lacang/nexus/actions/runs/51660542238**（attempt 2）；headSha `ad6b830db3d9c18537aa67c1dd2e47282a3f8b34`；状态 **completed / success**（workflow_dispatch，2026-12-24T20:20:42Z 创建，build 139s）。
  - 构建：macOS 15 / Xcode 16.4 / iOS 18.5 SDK / XcodeGen 2.49.1；`xcodegen generate` 成功；`xcodebuild` Release arm64 无签名成功；IPA `Nexus-0.7.0-unsigned.ipa` 4,179,552 bytes，SHA-256 `71d3a86804b87fbf6e7daa2a45dbbd1b960bdc64184df985b8b81701d9a22c75`（artifact 内 `Nexus-0.7.0.sha256`）。
  - 测试门禁（artifact `toolchain.txt`）：`NexusSelfTest: 138/138 checks passed, failures=0`；`NEXUS_SELFTEST_EXIT=0`；`swift test` 107 tests, 0 failures（含 2 个 UI `ErrorPresenterTests`）；`NEXUSHERMESKIT_TEST_EXIT=0`。
  - 说明：同一提交 attempt 1 的 `swift test` 曾报告 1 个失败；因 workflow 对 `xcodebuild` 输出做 `tail -60`，失败用例名未进入 GitHub log；attempt 2 同提交 107/107 通过，本地连续 5 次 107/107 通过。暂按异步时序/瞬时 flaky 记录，未定位到具体用例；建议 core owner 关注 `HermesClientTests`/`ReconnectTests` 的时序断言。
- 首次成功 run（前一实现提交 `c79d1ea`）：`https://github.com/lacang/nexus/actions/runs/51659870521`，success；IPA 4,180,169 bytes，SHA-256 `50d33f3ff7b84c1c22e8f7d8b93c3829de50558844d3b7521ea56e54d9397b59`。该 run 证明 SwiftUI UI 代码、`NexusHermesKitUITests`、`NexusSelfTest` 与 core tests 的 macOS 编译/测试链路可通过。
- 说明：workflow 只构建 IPA + preBuildScript 的 `NexusSelfTest` + `swift test`（`ios/run-core-tests.sh`）；本次未改 workflow。

## 8. M4 批次 2（P1）：设置中心、能力页、多服务器与会话管理

- 任务：`tsk_c1e3569d3f`；分支 `feat/hermeskit-ui-p1`；基线 `origin/feat/hermeskit-integration` `6aac4b3`。
- 代码提交：`b06f734`（诊断 capabilities 行；后续 docs 提交仅补记录）。
- 范围：只改 `Sources/NexusHermesKitUI/**`、`Tests/NexusHermesKitUITests/**`、`Localizable.xcstrings`、`docs/hermes-integration/UI.md`；未改 core `Protocol/Transport/Sessions/Events/Capabilities/Automations/Attachments/Voice/Notifications`、`project.yml`、`Package.swift`、workflow、master。

### 8.1 新增页面/功能

| 页面/入口 | 真实数据/操作 | 文件 |
|---|---|---|
| Hermes 设置中心 | 从会话列表右上“更多 → 设置”进入；服务器与连接、会话管理、模型、Skills、MCP、插件、定时任务、配置与环境、记忆、连接诊断、关于；未连接时能力页显示“请先连接服务器” | `Settings/HermesSettingsView.swift` |
| 服务器与连接管理 | 多服务器列表（名称/URL/当前/连接状态）；添加/切换/删除/断开/重连/清除凭据；每服务器凭据存 Keychain 分账号；旧 P0 单服务器凭据自动迁移为 `legacy` profile；连接 sheet 支持名称、URL、token 导入与获取说明 | `Settings/HermesServerStore.swift`、`HermesServersView.swift`、`HermesConnectionSheet.swift` |
| 连接诊断 | 复用 P0 六态/route/ready/watermarks/pending/attached/lastError；新增 `capabilities` 摘要行；不输出 token/消息正文 | `Diagnostics/HermesDiagnosticsView.swift` |
| 会话管理 | 本地过滤 + `searchSessions` 服务端搜索；重命名、置顶/取消置顶、归档/取消归档、删除；按会话打开模型/推理 picker | `Sessions/HermesSessionManagementView.swift`、`State/HermesWorkspaceModel.swift` |
| 模型设置 | `modelInfo`/`modelOptions`/`recommendedDefaultModel`/`setModel`；主/辅助模型、辅助任务槽位、推理强度；昂贵模型二次确认；保存仅对新会话生效提示；模型目录解析容错 | `Settings/HermesModelSettingsView.swift`、`State/HermesCapabilitiesModel.swift` |
| Skills | `skills` 列表/启用停用/锁定解锁/只读内容预览；revoked/locked 状态；搜索过滤 | `Settings/HermesSkillsView.swift` |
| MCP | `servers` 列表、启停、`testServer`、`removeServer`（二次确认）；测试结果/工具数；新建/安装给说明（未做） | `Settings/HermesMCPView.swift` |
| 插件 | `dashboardPlugins` 只读列表 + `pluginsHub` 已安装插件启停（`setAgentPluginEnabled`）；安装/更新给说明（未做） | `Settings/HermesPluginsView.swift` |
| 定时任务 | `jobs(profile:"all")`、`deliveryTargets`；创建（名称/调度/提示词/投递目标，表单校验）、暂停/恢复/立即触发/取消运行/删除（二次确认）；不自动重试 409 | `Settings/HermesAutomationsView.swift` |
| 配置/环境 | `config(includeDefaults:false)` + `env` 只读展示；`HermesConfigRedactor` 对敏感键值递归掩码；env 仅展示脱敏值；不调用 `revealEnv` | `Settings/HermesConfigEnvView.swift`、`Settings/HermesServerStore.swift` |
| 记忆 | 静态“服务端暂未提供/待接入”；不读取/写入真实记忆内容；原因见 §8.3 | `Settings/HermesMemoryView.swift` |

### 8.2 调用的真实 API

- 会话：`HermesClient.searchSessions(query:)`、`mutateSession(operation:"sidebar", payload:{pinned})`、`renameSession`、`archiveSession`、`deleteSession`、`setSessionModel`、`setSessionReasoning`（per-session picker 使用 `setSessionModel` 携带 reasoning）。
- 模型：`CapabilitiesService.modelInfo`、`modelOptions(includeUnconfigured:)`、`recommendedDefaultModel`、`setModel`（`ModelAssignment`，`confirmExpensiveModel` 二次确认）。
- Skills：`CapabilitiesService.skills`、`setSkillEnabled`、`setSkillLock`、`skillContent`。
- MCP：`MCPCapabilitiesService.servers`、`setEnabled`、`testServer(refresh:)`、`removeServer`。
- 插件：`CapabilitiesService.dashboardPlugins`、`pluginsHub`、`setAgentPluginEnabled`。
- 定时任务：`AutomationsService.jobs(profile:"all")`、`deliveryTargets`、`createJob`、`pauseJob`、`resumeJob`、`triggerJob`、`cancelJob`、`deleteJob`。
- 配置/环境：`ConfigEnvironmentCapabilitiesService.config(includeDefaults:false)`、`env()`；未调用 `revealEnv`/`setEnv`。
- 认证/连接：沿用 P0 `HermesClient` + `AuthSession` + `KeychainCredentialStore`；P1 按服务器 profile 分 Keychain account，`AuthSession` 使用同一 account。
- 未调用旧 `APIClient`/`AppModel` 网络；未改 core 服务。

### 8.3 未实现/缺口（真实原因）

- **OAuth/PKCE/ASWebAuthenticationSession**：未实现；连接页提供访问令牌/cookie 导入与获取说明（`servers.tokenHelp`）。原生 OAuth 需产品/服务端确认回调与 token 存储策略。
- **记忆**：M1 route index 只有 `GET /api/memory`（provider 状态）、`PUT /api/memory/provider`、`POST /api/memory/reset`；没有列表/搜索/编辑/删除端点，且 core 无对应服务；`HermesMemoryView` 显示“暂不可用”，不读取真实记忆。
- **MCP 新建/安装**：只做列表/启停/测试/删除；新建/安装需额外表单/目录与风险确认，留给 P2/后续。
- **插件安装/更新**：只做仪表盘只读 + 已安装启停；`installAgentPlugin`/`updateAgentPlugin` 不在本批 UI。
- **Skills 创建/编辑**：只读预览；不提供写入/创建（避免未经设计的内容编辑）。
- **定时任务编辑已有任务**：仅创建 + 生命周期操作；改名/改调度需 `updateJob` 表单，后续补。
- **服务器/智能体目录**：多服务器已支持；智能体/profile 目录仍无 core API（`runtime.describe` 未由 `HermesClient` 公开封装），不显示假列表。
- **连接诊断 `runtime.describe`**：core 未公开 `runtime.describe`；诊断页展示 `HermesDiagnostics` 的握手 capabilities 摘要与六态，不伪造 runtime 能力；建议 core 后续补 `runtimeDescribe()` 或 `HermesDiagnostics.runtime`。
- **多服务器 token 获取**：仅 token 导入；无 OAuth 登录；没有“从旧 App cookie 自动换 gateway token”。
- **真机/真实服务端**：本批只做本机/CI 编译与纯逻辑单测；未对真实生产/隔离网关执行写操作；未截图。测试数据仅合成。
- **UI 结构**：设置中心是 P0 工作区的 sheet；未新增 Tab，未改旧 `AppModel`/RootView；旧 `NEXUS_HERMES_UI_LEGACY` 回滚仍有效。

### 8.4 本地化

- `Localizable.xcstrings` 扩展到 **849 keys**（新增 P1 设置/服务器/能力/会话管理/定时任务/配置/记忆/诊断文案）；`sourceLanguage=zh-Hans`，849/849 `translated`。
- P1 临时根检查器结果：`OK localization check (source=zh-Hans, target=zh-Hans)`；`coverage 849/849`；`hardcoded total=0 english=0 cjk=0`；`missing=0`。
- 术语：智能体、服务商、会话、审批/允许/拒绝、定时任务、记忆提供方→“记忆服务商”；无未解释英文回退；动态标题/模型/工具/路径/配置值不翻译；配置敏感字段递归脱敏。
- 既有 3 条 `ProvidersView` 英文硬编码与旧 App 446 条中文 warning 仍不在本批范围；未改旧 App 文案。

### 8.5 测试/本地验证

- 本机 Linux Swift 6.1.2：`swift test` **170 tests, 7 skipped, 0 failures**（基线 166 + 新增 4 个 P1 纯逻辑测试；7 skipped 为既有 macOS 条件测试）。未改 core 测试。
- 新增 `Tests/NexusHermesKitUITests/P1LogicTests.swift`：URL 规范化（生产路径/尾斜杠/invalid）、配置敏感键递归脱敏、定时任务表单校验、服务器列表 UserDefaults 持久化。
- `swiftc -parse` 全部 UI Swift 文件通过；`swift package dump-package`（NexusHermesKit）通过。
- 本地化检查器见 §8.4；UI target 100%。
- 未在 Linux 编译 SwiftUI（依赖 macOS CI）；真机未验。

### 8.6 CI

- 触发：`GH_TOKEN` 环境变量注入，`workflow_dispatch` ref=`feat/hermeskit-ui-p1`，version=`0.7.0`，force=`true`。
- 首次 run `51664142278`（`0ab7672`）：编译失败，2 个错误（`currentHTTPClient` actor isolation、`profile.serverURL` String→URL）；已修复。
- 第二次 run `51664398837`（`28dd437`）：attempt 1 编译通过，`swift test` 1 个瞬时失败；attempt 2 **success**（build 152s；`NexusSelfTest 138/138`；`NEXUSHERMESKIT_TEST_EXIT=0`；IPA 5,197,158 bytes；SHA-256 `fb673d9b...`）。本地 `swift test` 170/7 skipped 全绿。
- **最终代码 run**：**`https://github.com/lacang/nexus/actions/runs/51665458280`**（`b06f734`，诊断 capabilities 行）；**attempt 1，completed / success**（build 144s；`NexusSelfTest 138/138`；`NEXUSHERMESKIT_TEST_EXIT=0`；IPA 5,201,796 bytes；SHA-256 `d867427bccbf9bec51b35233fe5a5edc374994cce3932acba6bf628f93fa1fb5`）。
- 说明：`toolchain.txt` 的 `grep tail -1` 只保留最后一个 XCTest suite 的“Executed 7 tests”（UI suite），不代表总测试数；CI 退出码 0 说明 `NexusSelfTest` + 全部 `swift test` 通过；完整 170 tests 见本机运行。
- 同前批风险：`xcodebuild` 输出被 `tail -60` 截断，若 `swift test` 失败无法从 GitHub log 定位到具体用例；若再次出现，建议 workflow 上传 `build.log` 或让脚本输出失败用例名（需 workflow 权限）。

### 8.7 手工验收点（真机/隔离网关）

- 服务器页：添加 `https://120.53.91.20:8082/hermes-app` + session token；切换/断开/重连/删除/清除凭据；旧 P0 凭据迁移；连接失败/401/403/网络离线。
- 设置中心：未连接时各能力页空态；连接后逐页加载；切服务器后重新进入能力页。
- 模型：当前/推荐/主模型保存；辅助模型+任务槽位；昂贵模型 `confirm_required` 二次确认；保存提示仅新会话生效；无模型/目录空/403。
- Skills：启停、锁定、查看内容、revoked；MCP：启停/测试/删除、测试失败；插件：仪表盘只读、已安装启停；定时任务：创建校验、暂停/恢复/触发/取消/删除、409/403；配置/环境：脱敏、不 reveal、无 env；会话管理：搜索、置顶、重命名、归档、删除、按会话模型/推理；记忆：暂不可用说明。
- 回滚：`NEXUS_HERMES_UI_LEGACY` 仍恢复旧 `HermesChatView`；P1 设置/模型页不影响 P0 对话。

## 9. M4 批次 3（P2）：附件、语音、通知与权限

- 任务：`tsk_3239fccfdb`；分支 `feat/hermeskit-ui-p2`；基线 `e46f76c`（P1 分支）。
- 实现提交：`9c206f2`；docs 提交仅补记录。
- 范围：`Sources/NexusHermesKitUI/**`、`Tests/NexusHermesKitUITests/**`、`Localizable.xcstrings`、`ios/project.yml`（仅 Info.plist 权限文案）、本文档；**未修改** `ios/NexusCore/**`、core Protocol/Transport/Sessions/Events 等（通知事件直接使用现有 `HermesClient.events()`；附件直接使用现有 `HermesClient.send(attachments:)` 与 `HermesAttachmentService`）。

### 9.1 新增功能/页面

| 功能 | 实现 | 文件 |
|---|---|---|
| 图片/文件附件 | composer 新增 PhotosPicker（最多 4 张图片）+ fileImporter；待发送附件缩略图/名称/大小/状态/移除；类型分类与大小校验（图片 25 MiB、文件 16 MiB、媒体 64 MiB）；上传到 `HermesAttachmentService`；随 `prompt.submit` 的 `attachments[{path,mime,name}]` 发送；失败保留草稿/附件并可重试 | `Conversation/HermesAttachmentViews.swift`、`State/HermesAttachmentPolicy.swift`、`State/HermesWorkspaceModel.swift`、`Conversation/HermesComposerView.swift` |
| 消息附件 | 用户消息附件 chip：本地图片缩略图（本次会话内 `localAttachmentPreviews[path]`）+ 服务端 path/mime/name；不丢发送后的引用 | `Conversation/HermesMessageViews.swift`、`State/HermesWorkspaceModel.swift` |
| 听写 | 麦克风录音（AVAudioRecorder，AAC/M4A）→ 停止 → `HermesVoiceService.transcribe` → 结果追加到 composer 草稿（可编辑后发送）；权限/空录音/转写失败明确错误，不伪造结果 | `Conversation/HermesAudioSupport.swift`、`Conversation/HermesComposerView.swift`、`ios/project.yml` Info.plist |
| 朗读 | assistant 消息“朗读/停止朗读”；`HermesVoiceService.speak` → data URL 解码 → AVAudioPlayer 播放；停止真实停止；错误显示原因 | `Conversation/HermesAudioSupport.swift`、`Conversation/HermesMessageViews.swift`、`Conversation/HermesConversationView.swift` |
| 应用内通知 | 处理 `notification.show/clear`、审批/追问、`error`、后台完成事件；顶部横幅 + 铃声按钮未读数 + 通知中心（查看/标已读/全部已读/单条清除/全部清除） | `State/HermesNotificationRouting.swift`、`Notifications/HermesNotificationCenter.swift`、`HermesWorkspaceView.swift`、`Sessions/HermesSessionsView.swift` |
| 本地系统通知 | `UNUserNotificationCenter` 首次事件/按钮请求授权；审批/追问/错误/后台完成/`notification.show` 调度本地通知；前台由 in-app 横幅呈现，系统通知在后台/锁屏展示；点击默认打开 App | `Notifications/HermesNotificationCenter.swift` |
| 权限文案 | `project.yml` 新增中文 `NSCameraUsageDescription`、`NSPhotoLibraryUsageDescription`、`NSMicrophoneUsageDescription`；未使用 Apple Speech，故不声明 `NSSpeechRecognitionUsageDescription`；通知权限由 `UNUserNotificationCenter` 请求（无需 Info.plist 用途说明） | `ios/project.yml` |

- 未新增 Tab/导航壳；入口仍在 `HermesWorkspaceView`（composer、消息行、会话列表 header、通知 sheet）。
- 回滚：仍由 `NEXUS_HERMES_UI_LEGACY` 恢复旧 `HermesChatView`；P2 附件/语音/通知均不改变 P0/P1 旧路径。

### 9.2 调用的真实 API / 协议

- 附件：`HermesAttachmentService.uploadChatImage(data:filename:)`、`uploadChatFile(data:fileName:mimeType:)`、`uploadChatMedia(data:filename:)`；`HermesClient.send(sessionID:text:attachments:[JSONValue],queued:)`（existing）；`AttachmentLimits` 上限；`AttachmentDataURL.decode` 用于语音播放。
- 语音：`HermesVoiceService.transcribe(audio:mimeType:"audio/mp4")`、`speak(text:)`；AVAudioRecorder/AVAudioPlayer（UI 层，不新增 core 依赖）。
- 通知：`GatewayEvent.kind`（`.notificationShow/.notificationClear/.backgroundComplete/.btwComplete/.error`）+ `approval.request`/`clarify.request` 事件；`UNUserNotificationCenter` 本地通知；未使用 APNs/私有 relay。
- 未改 core 服务/协议；`HermesClient.events()` 已透传通知事件（P1/P0 既有能力）。

### 9.3 限制/未实现（真实原因）

- **APNs / 私有中继未实现**：应用被 iOS 挂起后无法收到审批/完成通知；本地通知只在 App 运行/刚进入后台时有效。通知中心明确显示 `notifications.remoteUnsupported`。需要官方 mobile connector 的 relay/APNs 证书与设备 token 注册（M3 服务线 B 只提供 pair/设备队列，未实现 push relay）。远程推送、通知内审批、通知动作/深链属于 P3。
- **前景系统通知**：为避免与 in-app 横幅重复，`UNUserNotificationCenterDelegate.willPresent` 返回空；前台只显示 in-app 横幅/通知中心，后台/锁屏显示本地系统通知。点击通知默认打开 App，未实现按 session 定位（无深链/路由注入）。
- **语音**：听写使用服务端 `/api/audio/transcribe`，不接 Apple Speech，故无 `NSSpeechRecognitionUsageDescription`；朗读依赖服务端 `/api/audio/speak` 返回 data URL，TTS 依赖服务端配置/额度；不支持实时语音/流式录音；录音权限在 iOS 用 AVAudioSession、macOS 用 AVCaptureDevice。
- **相机**：新增了相机用途说明，但本批 UI 只提供 PhotosPicker / fileImporter，未做相机拍摄入口（避免未验证的相机流程）。
- **附件**：上传为“发送前逐项上传”；无上传百分比/断点续传/后台继续；仅会话内本地预览（`localAttachmentPreviews` 不持久化）；大文件仅本地校验，网络超时/服务端 413 显示真实错误；不支持直接粘贴图片/相机。
- **通知去重**：按 router key（gateway key/id、approval prompt_id、background task_id、error message）去重；若服务端同一提示不断换 key 会重复；`notification.clear` 只清除同 key，`scope=all` 清除全部。
- **通知权限**：首次通知/首次打开通知中心时请求；用户拒绝后仅 in-app 通知；不提供跳转系统设置深链（仅提示）。
- **未做**：Live Activity、Share Extension、App Intents、Device Access、独立通知设置页（P0/P1 已有 settings 入口，但通知/语音设置未做成完整设置子页；当前入口是通知中心 sheet + composer 按钮）。按 brief 列为后续。
- **真机未验**：本批仅 macOS CI 编译 + Linux 纯逻辑测试；麦克风/播放、PhotosPicker、fileImporter、通知授权/本地通知、后台/锁屏行为需 M5 真机验收。

### 9.4 本地化

- `Localizable.xcstrings` 扩展为 **886 keys**（新增 P2 附件/语音/通知/权限状态/错误文案）；`sourceLanguage=zh-Hans`，886/886 `translated`；动态文件名/模型/通知正文/服务端错误不翻译。
- 检查器（临时根仅 UI target）：`OK localization check (source=zh-Hans, target=zh-Hans)`；`coverage 886/886`；`missing=0`；`hardcoded=0`；`english=0`；`cjk=0`。
- 术语：服务商、审批/允许/拒绝、智能体、会话；通知/本地通知/后台/锁屏；无未解释英文；配置/通知正文动态值不翻译。

### 9.5 测试与本地验证

- 本机 Linux Swift 6.1.2：`swift test` **174 tests, 7 skipped, 0 failures**（基线 170 + 新增 4 个 P2 纯逻辑测试；7 skipped 为既有 macOS 条件测试）。未改 core 测试，现有 170 项保持通过。
- 新增 `Tests/NexusHermesKitUITests/P2LogicTests.swift`：附件类型/上限/空文件；语音状态机；通知路由（show/clear/approval/background/error）与 feed 去重/清除/已读。
- `swiftc -parse` 全部 UI Swift 文件通过。
- 本地化检查器见 §9.4。
- 未在 Linux 编译 SwiftUI/AVFoundation/UserNotifications；macOS CI 是真实编译门禁。

### 9.6 CI

- 触发：`GH_TOKEN` 环境变量注入，`workflow_dispatch` ref=`feat/hermeskit-ui-p2`，version=`0.7.0`，force=`true`。
- Run：**https://github.com/lacang/nexus/actions/runs/51666937961**；headSha `9c206f26c7a8ddb90fd1f5339c95feefab19949b`；**attempt 1，completed / success**（build 156s；`NexusSelfTest 138/138`；`NEXUSHERMESKIT_TEST_EXIT=0`；IPA 5,365,472 bytes；SHA-256 `3eaebdbfc50345301e4a9a1ae77a73755490eecf3635e82fc23fbaba96b4795a`）。
- `toolchain.txt` 的测试行仍只显示最后一个 XCTest suite（UI suite 7 tests），因为脚本 `grep tail -1`；CI 退出码 0 表示全部 `swift test` 通过；完整 174 tests 见本机运行。
- 未改 workflow；若后续 core `swift test` 再出瞬时失败，仍受 `xcodebuild | tail -60` 日志截断限制，建议有 workflow 权限者上传 `build.log`。

### 9.7 手工验收点（真机/隔离网关）

- 附件：PhotosPicker 单/多图、fileImporter 文件、权限拒绝、超限（25/16/64 MiB）、空文件、上传失败重试、移除后发送、纯附件无文本发送、消息流本地缩略图/服务端引用、重启后本地预览消失但服务端引用仍在。
- 语音：麦克风首次授权/拒绝、录音 3–5 秒转写、空录音/服务端 401/403/5xx 错误、转写文本进 composer 可编辑；朗读按钮播放/停止、TTS 未配置/服务不可用错误、切后台音频会话。
- 通知：gateway `notification.show/clear`、审批/追问/错误/后台完成；in-app 横幅/未读数/通知中心标已读/清除；首次授权/拒绝/允许；后台/锁屏本地通知；点击通知打开 App；确认无 APNs 时不伪造远程推送。
- 回归：P0 对话/审批/追问、P1 设置/多服务器/能力页不受影响；`NEXUS_HERMES_UI_LEGACY` 可回滚。

### 9.8 后续（P3 建议）

1. 通知：官方 APNs/私有 relay 与 connector pair/install_key 接入、Notification Service Extension、通知动作（审批/追问）、点击深链到会话、静音时段/仅离开时模式、通知设置页。
2. 语音：实时语音/流式转写 WS、Apple Speech 兜底（按需）、TTS/STT lease 与音频会话完善、朗读自动停止/语速/音色。
3. 附件：相机拍摄、粘贴图片、上传进度/重试队列/后台上传、附件下载/分享/预览、持久化本地缩略图。
4. Live Activity/Widget、Share Extension、App Intents、Device Access（按 P0/P1 约定）。

## 10. M4 批次 4（P3）：Live Activity/灵动岛、App Intents、深链与相机

- 任务：`tsk_52ee952a3a`；分支 `feat/hermeskit-ui-p3`；基线 `8bd3c49`（代码状态 `df6b566`）。
- 代码提交：`b1748a3`（A/B/C：深链、App Intents、相机、通知深链）；`dccc6a3`（本地 Live Activity/Widget 扩展）；`3a17d5d`（ActivityKit API 需 iOS 16.2 的修复）。最终树与 `3a17d5d` 相同（`57e2812` 的 Live Activity 映射纯逻辑抽取因 CI 计费阻断未保留，已由 `26dbd7f` 回退）；docs 提交仅补记录。
- 范围：`Sources/NexusHermesKitUI/**`、`ios/Widgets/**`（新扩展）、`ios/App/NexusApp.swift`、`ios/project.yml`（仅新增 URL scheme / NSSupportsLiveActivities / widget 扩展 target）、`Tests/NexusHermesKitUITests/P3LogicTests.swift`、`Localizable.xcstrings`、本文档。**未改** `NexusCore` 源码/资源、core 协议/状态机、Workflow、master。

### 10.1 A) App Intents / 快捷指令 + URL scheme

- **URL scheme**：新增 `nexus-hermes`（`project.yml` 的 `CFBundleURLTypes`；不替换原有 `nexus`）。
  - `nexus-hermes://conversation?session_id=<id>`（也接受 `chat?session=`）
  - `nexus-hermes://new?prompt=<text>`（新建会话并预填提示词）
  - `nexus-hermes://notifications`、`nexus-hermes://settings`
- **解析**：`State/HermesDeepLink.swift`（Foundation-only，Linux 可测）；`HermesDeepLink.parse/url`。
- **路由**：`State/HermesDeepLinkRouter.swift`（`@MainActor ObservableObject`，`shared`）。`NexusApp` 用 `.onOpenURL` 接收并设置 `pending`/`presentWorkspace`；以 `.sheet` 打开 `HermesRootView`（不修改 `NexusCore.RootView`）。`HermesWorkspaceView` 在 `.task`（冷启动）和 `.onChange(pending)`（热启动）消费 deep link。
- **工作区动作**：`HermesWorkspaceModel.apply(deepLink:)`：
  - `conversation`：设置 `pendingOpenSessionID`，会话列表用隐藏 `NavigationLink(isActive:)` 进入对应会话；
  - `new`：调用 `createSession`，把 prompt 追加到草稿，再进入会话；
  - `notifications`/`settings`：打开通知中心/设置 sheet。
  - 无已保存服务器连接时 `new` 打开连接设置并放弃本次图标深链的 prompt（不伪造会话）；连接后需重新触发。
- **App Intents**：`AppIntents/HermesAppIntents.swift`（`#if os(iOS) && canImport(AppIntents)`）：
  - `HermesOpenChatIntent`（“打开 Hermes 对话”）
  - `HermesNewChatIntent`（“新建 Hermes 会话并预填提示词”，参数 `prompt`）
  - `HermesAppShortcuts`（App Shortcuts：打开/新建；`shortTitle` 与 Intent title/description 使用 Localizable key）。
  - `perform` 直接写 `HermesDeepLinkRouter.shared` 的 pending（`openAppWhenRun = true`），由工作区消费；不私自打开外部 URL。
- **本地化**：Intent title/description、Shortcut shortTitle/参数标题进入 `Localizable.xcstrings`（`app.intents.*`）；**App Shortcut phrases 仍为中文直出**（`"打开 \(.applicationName) 对话"` 等），未单独建 `AppShortcuts.strings/xcstrings`；这是已知限制，后续按 App Shortcuts 本地化规范补。
- **冷/热启动**：`NexusApp` 的 `.onOpenURL` 处理冷启动；工作区 `.task` 消费路由缓存；热启动通过 `@Published pending` 的 `onChange` 消费。由于不修改 `NexusCore`，深链以 sheet 打开 Hermes 工作区，而非切换现有 App Tab。

### 10.2 B) 相机拍摄附件

- `Conversation/HermesCameraPicker.swift`：iOS 使用 `UIImagePickerController`（`sourceType = .camera`，`mediaTypes = ["public.image"]`，禁止编辑），拍摄后 JPEG 0.82 压缩；失败/取消回调；macOS/预览返回“相机不可用”占位（入口仅 iOS 显示）。
- `HermesCameraAccess`：检查 `UIImagePickerController.isSourceTypeAvailable(.camera)`，`AVCaptureDevice.authorizationStatus/requestAccess(for: .video)`；拒绝/受限提示 `attachments.camera.permissionDenied`；不可用提示 `attachments.camera.unavailable`。
- composer 增加相机按钮（`camera.fill`）；拍摄数据走既有 `HermesWorkspaceModel.addAttachment` → 图片类型/25 MiB 校验 → `HermesAttachmentService.uploadChatImage` → 随 prompt 发送；不新增权限（`NSCameraUsageDescription` 已存在）。
- 真机/模拟器：模拟器无相机，显示不可用；iOS 真机首次会触发系统相机权限；拒绝后不重复弹窗，提示去系统设置。

### 10.3 C) 通知/深链增强

- 本地通知 `userInfo` 已带 `session_id`；`HermesNotificationCenter` 的 `UNUserNotificationCenterDelegate.didReceive` 解析后写 `HermesDeepLinkRouter.shared.handle(.conversation(sessionID:))`（无 session 则 `.notifications`）。
- 应用内横幅点击：`HermesNotificationBannerOverlay` 回调记录；有 session 时设置 `pendingOpenSessionID` 并关闭横幅，否则打开通知中心（仅对当前工作区）。
- 通知中心行点击：`HermesNotificationCenterView(onOpenSession:)` 关闭 sheet 并设置 `pendingOpenSessionID`。
- 去重仍按 router key（见 §9）；系统通知点击默认打开 App，经路由进入工作区对应会话；冷启动仍依赖 `NexusApp` 的 `.onOpenURL`/通知 delegate 与工作区 `.task` 消费。
- **限制**：无 APNs/私有 relay；后台被挂起时无法收到；通知内审批/动作/完整深链参数未实现；多工作区场景下 `HermesDeepLinkRouter.shared` 只保留最新 pending。

### 10.4 D) 本地 Live Activity / 灵动岛（已实现）

- **实现**：`State/HermesLiveActivity.swift`（ActivityKit，iOS 16.2+）：
  - `HermesActivityAttributes`：`sessionID` + `ContentState { title, phase, toolName?, updatedAt }`；**仅标题/阶段/工具名/时间，不含消息正文、路径、凭据**。
  - `HermesLiveActivityManager`：只本地 `Activity.request/update/end`（`pushType: nil`）；不注册/更新 Activity push token，不实现远程 Live Activity 更新。
  - `HermesWorkspaceModel.refreshSession` 在活跃会话 turn 运行时 start/update；`toolRunning` 展示工具名；`waitingInput`/`stopping` 映射阶段；非运行/失败/完成时 `endIfSession`；切换会话会结束旧 Activity 再开新 Activity。
- **扩展**：`ios/Widgets/NexusHermesWidgets.swift`，`@main WidgetBundle` + `ActivityConfiguration`：锁屏视图、灵动岛 expanded/compact/minimal；`widgetURL` 用 `HermesDeepLink.conversation(sessionID:)` 点击回会话；`activityBackgroundTint` 深色背景。
- **工程**：`project.yml` 新增 `NexusHermesWidgets`（`type: app-extension`，`deploymentTarget iOS 16.2`，bundle `com.tianshu.nexus.hermeswidgets`，`NSExtensionPointIdentifier=com.apple.widgetkit-extension`，`SKIP_INSTALL=YES`，`APPLICATION_EXTENSION_API_ONLY=YES`）；App target 依赖该扩展；App Info `NSSupportsLiveActivities=true`。
- **CI 验证**：`51671649771`（`3a17d5d`）success；下载 IPA 检查 `Payload/Nexus.app/PlugIns/NexusHermesWidgets.appex/` 存在（含 `NexusHermesWidgets` 二进制、Info.plist、资源 bundle）；App Info `NSSupportsLiveActivities=True`，扩展 `MinimumOSVersion=16.2`，URL schemes 含 `nexus` 与 `nexus-hermes`。
- **范围/限制**：
  - 仅本地 Activity；无远程 push token 更新；App 被挂起/杀死后不会继续更新；Live Activity 仅当前活跃会话，不并行展示多会话。
  - ActivityKit `ActivityContent/update/end/request` 在该 SDK 实际要求 iOS 16.2+（16.1 编译失败）；**iOS 16.0–16.1 不显示 Live Activity**（App 仍支持 16.0；扩展 min 16.2）。若需 16.1，需要兼容旧 API 或提升全 App 最低版本，未做。
  - 不含敏感内容；Tool 名/会话标题来自服务端动态值；Live Activity 阶段字符串由 App 本地化后写入，Widget 不重新本地化。
  - 未做多语言 Widget 资源；Widget 只显示 App 写入的标题/阶段/工具名/时间。
  - 未实现 Live Activity 的 App Intents 交互按钮/按钮意图；点击仅 `widgetURL` 回会话。
  - Android/其他平台不适用；未真机验证灵动岛/锁屏布局/动态更新/挂起。

### 10.5 本地化

- `Localizable.xcstrings` 扩展到 **896 keys**；新增 `app.intents.*`、相机错误/不可用提示；`sourceLanguage=zh-Hans`，896/896 `translated`。
- UI 临时根检查器：`OK`；`coverage 896/896`；`missing=0`；`hardcoded=0`；`english=0`；`cjk=0`。
- 新增静态文案均走 `L10n`（App Intents 的 `LocalizedStringResource` 使用 `app.intents.*` key；参数标题也使用 key）；动态标题/阶段/工具名/会话不翻译；Widget 不新增静态文案。
- **未覆盖**：App Shortcut phrases 中文直出、未单独 `AppShortcuts.strings`；Widget 扩展无独立 `Localizable.xcstrings`（无静态用户文案，只有 App 传入的动态值）；AppIntents 系统快捷指令名称/短语的完整本地化需后续补。

### 10.6 测试与本地验证

- 本机 Linux Swift 6.1.2：`swift test` **177 tests, 7 skipped, 0 failures**（基线 174 + 新增 3 个 P3 深链解析/往返测试；7 skipped 为既有 macOS 条件测试）。未改 core 测试。
- `P3LogicTests`：`conversation?session_id`/`chat?session`、`new?prompt` 中文 percent-encoding、`notifications`/`settings`、非法 scheme/path、URL round-trip。
- 相机/附件校验复用 `HermesAttachmentPolicy` 的 25/16/64 MiB 与类型测试；通知路由复用 `HermesNotificationRouting`/`HermesNotificationFeed` 测试；Live Activity 阶段映射当前在 iOS 代码内（ActivityKit 不可 Linux 单测），由 macOS 编译 + 真机验收。
- `swiftc -parse` 全部 UI Swift 文件通过；`ios/Widgets` 文件由 macOS CI 编译验证。
- 本地化检查器见 §10.5。

### 10.7 CI

- **(A/B/C) run**：`https://github.com/lacang/nexus/actions/runs/51670514640`（`b1748a3`，attempt 1，success；build 通过；当时 177 tests/7 skipped、0 failures）。验证深链/App Intents/相机/通知增强。
- **(A/B/C + Live Activity) 最终成功 run**：**https://github.com/lacang/nexus/actions/runs/51671649771**（`3a17d5d`，attempt 1，**success**；build 169s；`NexusSelfTest 138/138`；`swift test` **177 tests, 7 skipped, 0 failures**；`NEXUSHERMESKIT_TEST_EXIT=0`；IPA **8,223,238 bytes**；SHA-256 **`50eac5eb3f5f6f466c809457eb89b6b4e62ce6845c2678a59d97a6a4e82bad65`**）。IPA 含 `Payload/Nexus.app/PlugIns/NexusHermesWidgets.appex/`。
- **后续回退/计费阻断**：`57e2812`（Live Activity 阶段映射纯逻辑抽取）触发 run `51672226650` 时 GitHub Actions 直接报账户计费/消费上限（guard 7s 失败，build 未启动；rerun attempt 2 同样失败），与代码/编译无关；已将 `57e2812` 回退为 `26dbd7f`，最终树与已成功验证的 `3a17d5d` 完全一致。**因此最终代码仍为 `51671649771` 已验证的树**；`57e2812` 的额外映射测试未保留。若需补该纯逻辑测试，需等 Actions 计费恢复后重跑。
- 之前 `dccc6a3` 的 Live Activity 首次 run `51671081037` 失败原因：ActivityKit API 实际要求 iOS 16.2（16.1 编译错误）；`3a17d5d` 已修复并成功。
- 未改 workflow；日志仍受 `xcodebuild | tail -60` 截断影响，但本次成功 run 的 `toolchain.txt` 已输出完整 177 tests/7 skipped 汇总（集成基线 `run-core-tests.sh` 已改进）。

### 10.8 手工验收点（真机）

- **深链**：冷启动/热启动分别打开 `nexus-hermes://conversation?session_id=...`、`nexus-hermes://new?prompt=...`、`notifications`、`settings`；已连接/未连接；App Intents 快捷指令（“打开 Hermes 对话”“新建 Hermes 会话并预填提示词”）；快捷指令短语是否显示中文（App Shortcuts 本地化限制）；sheet 关闭后回原 App 状态。
- **相机**：真机相机可用、首次权限允许/拒绝、取消、拍摄后 JPEG 压缩、25 MiB 校验、上传失败重试、无文本仅图片发送；模拟器/未授权提示。
- **通知/深链**：本地通知带 `session_id` 点击进对应会话；应用内横幅/通知中心行点击进会话；无 session 打开通知中心；冷启动通知点击；去重/清除。
- **Live Activity**：iOS 16.2+ 真机开始/更新/结束；锁屏/灵动岛 expanded/compact/minimal；工具阶段/等待输入/停止；切会话结束旧 Activity；无敏感内容；App 挂起/杀死后不继续更新；点击回会话；iOS 16.0–16.1 不显示（预期限制）。

### 10.9 后续（P4 建议）

- Live Activity 远程 push token 更新/ActivityKit push（需 APNs 与官方 connector/私有 relay）；Activity 按钮意图；多会话/多 Live Activity 选择；Widget 独立本地化；iOS 16.1 兼容策略或最低版本决策。
- App Shortcuts phrases 的 `AppShortcuts.strings/xcstrings` 完整本地化；App Intent 参数/对话/错误本地化；通知深链路由到非 sheet 的现有 Tab（需要 `NexusCore` 入口配合）。
- Share Extension、Notification Service Extension、Device Access、通知动作/审批内联、APNs 远程推送。
- 相机拍摄后编辑/多图/HEIC 转码策略；附件上传后台上传/队列。
