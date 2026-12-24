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
