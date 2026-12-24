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
