# NexusHermesKit 模块映射与接入清单

> 配套主报告：`research/hermes-ios/AUDIT-REPORT.md`。基线 HEAD `4cb9371`（分支 `feat/hermes-official-ios-integration`）。所有行号均为当前 worktree 只读结果。

## 0. 结论先行

- 现有 Hermes 能力不是“一个模块”，而是散落在 `AppModel+Chat`、`AppModel+Dot`、`ChatView`、`DotView`、`Models`、`APIClient` 中的**按 agent 维度的全局状态 + 一次性 SSE**。NexusHermesKit 的第一刀应是**状态与事件模型**（Sessions/Messages/Events），不是先换 UI。
- 模块按 13 个领域划分；现有代码没有 `ios/Modules/`，本专项新建目录尚未接入。接入分两步：先核心库（Foundation-only），再 UI 包；**避免 `NexusCore ↔ NexusHermesKitUI` 循环依赖**。
- 推荐先用纯逻辑包 + `swift test` 建 CI 门禁，再接模拟器 UI 测试。现有 `NexusSelfTest` 可保留为 smoke，但需升级为 XCTest 或至少纳入 CI。
- 版本：HEAD 0.4.0(5)，当前发布 0.6.1(11)（主工作树未提交元数据，无 tag/提交）；专项分支建议 0.7.0(12)，发布元数据只在发布阶段经确认后更新。

## 1. 模块责任与文件映射（复用 / 新增 / 替换）

图例：**R** 复用；**A** 新增；**S** 替换；**M** 迁移/拆分。现有路径相对 `ios/NexusCore/Sources/NexusCore/`，除非另有前缀。

| 模块 | 现有实现与行号 | 当前问题 | 处理 | 新落点 |
|---|---|---|---|---|
| **Transport** | `APIClient.swift:10-31`（APIError）、`34-68`（URL/请求）、`70-105`（会话配置/raw/decode）、`107-117`（错误文本）、`148-185`（multipart/附件 URL）；`AppModel+Chat.swift:37-53`（streamSSE）；`AppModel.swift:526-572`（eventLoop）；`Models.swift:1120-1176`（SSEParser/StreamEvent） | 无重试/统一错误分类；聊天流无重连；`URLError` 直出英文 `localizedDescription`；未记录 turn 游标 | **M/R/S** | `NexusHermesKit/Sources/NexusHermesKit/Transport/{HTTPClient,SSEClient,APIError,RetryPolicy,RedactingLogger}.swift` |
| **Auth** | `APIClient.swift:134-146`（login）、`194-232`（Keychain）；`AppModel.swift:194-281`（bootstrap/login/logout/clear/401）；`AppModel.swift:591-626`（Face ID/敏感解锁）；`RootView.swift:79-181`（登录/锁屏） | 401 处理散落；部分 `try? raw` 不处理 401；无服务地址校验抽象；`biometricAvailable` 仅启动刷新 | **M/S** | `Auth/{AuthSession,CredentialStore,KeychainCredentialStore,BiometricGate}.swift`；旧 `KeychainStore` 保留为适配器 |
| **Sessions** | `AppModel+Chat.swift:56-149`（列表/overlay/重命名/归档）、`183-217`（选择/新建）；`AppModel+Dot.swift:13-97`（Dot 状态/会话）；`Models.swift:223-243`（SessionItem）、`294-308`（overlay）；`ChatView.swift:776-878`；`DotView.swift:56-114` | 状态 per-agent；切会话/新建会覆盖进行中的流（`AppModel+Chat.swift:183-187,197-217`）；无分页；`/messages` 截断 120 条 | **S** | `Sessions/{SessionStore,Session,SessionOverlayService}.swift`；UI 在 `NexusHermesKitUI/Sessions/` |
| **Messages** | `AppModel+Chat.swift:78-90`（loadMessages）、`219-322`（send/stop）；`AppModel+Dot.swift:65-78,99-175`；`Models.swift:182-197`（ChatMessage）、`235-240`（MessageRow）；`DesignSystem.swift:375-470`（气泡）；`ChatView.swift:671-774`；`DotView.swift:225-279` | 无服务端消息 ID；本地 UUID；完成后整表覆盖；无幂等；错误文本进入消息数组 | **S/M** | `Messages/{MessageStore,OutgoingTurn,MessageReconciler}.swift`；复用气泡 UI，后续移入 UI 包 |
| **Events** | `Models.swift:1120-1176`（SSE/StreamEvent）、`336-...`（TaskEvent）、`603-660`（TaskV2/Detail）；`AppModel.swift:505-572`；`TasksView.swift:382-390`（时间线）；`AppModel+Operations.swift:28-47`（任务详情/停止） | 聊天流无事件类型化（仅 `type` 字符串 switch）；`tool` 无 call id/参数/结果；丢弃 `activities`；任务事件与聊天 turn 未关联 | **A/R** | `Events/{HermesEvent,TurnState,EventReducer,TaskEventBridge}.swift`；复用 `SSEParser` 与 `TaskV2Detail` 视图结构 |
| **Capabilities** | iOS 无；服务端 `prototype/providers_api.py:1152`（模型档位）、`1174-1180`（技能目录）；`prototype/server.py:1950-1960`（工具/技能）；`prototype/server.py:2597-2650`（routed-message 路由锁） | 0.6.1 的档位/路由/技能未进 HEAD iOS | **A** | `Capabilities/{ModelCatalog,ToolSkillCatalog,RouteLock}.swift` |
| **Automations** | iOS 无 Hermes 定时任务；仅 DSH schedules 只读（`AppModel+Chat.swift:355-361`）；敏感解锁 `AppModel.swift:619-626`；服务端 `/api/nexus/schedules`（`prototype/server.py:1962-2005`，需 elevated） | 无 Hermes `/api/jobs` 客户端；无创建/编辑/暂停/运行/删除 UI | **A** | `Automations/{HermesJobsService,JobFormModel}.swift`；复用 `UnlockSheet` |
| **Voice** | iOS 无；服务端 TTS `GET/POST /api/nexus/speech`（`prototype/server.py:2508-2568`）；`/api/voice`（`2932`）；`prototype/voice_rt.py`（全双工，默认未配置） | 无音频播放/麦克风权限；无 TTS 配置态 | **A** | `Voice/{SpeechService,SpeechPlayer}.swift`（TTS 先行；ASR/全双工待 M1） |
| **Attachments** | `APIClient.swift:148-185`；`AppModel+Chat.swift:151-181`；`ChatView.swift:635-640,699-774,880-897`；`SharedViews.swift:95-197` | picker 逻辑重复；无相册/相机；无缓存/断点重试；图片 base64 进消息（8MB/张，服务端最多 4 张） | **M/S** | `Attachments/{AttachmentService,AttachmentPicker,Limits}.swift`；`AttachmentPreviewSheet` 复用/迁移 |
| **Notifications** | `AppModel.swift:375-407`；`Models.swift` NotifItem；`SharedViews.swift:333-416`；`OpsView.swift` | 仅应用内；无 `UNUserNotificationCenter`/APNs | **A/R** | `Notifications/{InboxStore,LocalNotifier}.swift`；应用内中心保留 |
| **Localization** | 无资源；`ios/NexusCore/Package.swift:6` 仅 `defaultLocalization: "zh-Hans"`；全部中文硬编码（如 `DotView.swift:25,64,94`） | 无 String Catalog、无英文回退；错误文案与 UI 文案混在逻辑与后端 | **A** | `Localization/Localizable.xcstrings` + `L10n` 访问器；首期只抽 Hermes 模块 |
| **Views** | `RootView.swift:3-222`（壳/登录/锁屏/全局工具栏）；`ChatView.swift:12-98`（引擎切换）、`596-898`（Hermes 对话）；`DotView.swift:3-280`；`DesignSystem.swift`；`SharedViews.swift` | Hermes 两个视图各自实现 composer/滚动/在线 PILL；无过程展示；键盘仅系统默认；状态无重试入口 | **A/S** | `NexusHermesKitUI/Sources/NexusHermesKitUI/{HermesChatView,HermesDotView,HermesSessionsView,ToolTimelineView}.swift` |
| **Tests** | `Tests/NexusSelfTest/main.swift:1-304`；`ios/NexusCore/Package.swift:10-15` | 非 XCTest、无 testTarget、CI 未运行；版本断言 `main.swift:103` | **A/R** | `NexusHermesKit/Tests/NexusHermesKitTests/**`；CI 接入见 `TEST-PLAN.md` |

## 2. 目标包结构与 `project.yml` 接入

### 2.1 包结构（建议）

```text
ios/Modules/NexusHermesKit/
  Package.swift
  Sources/
    NexusHermesKit/          # Foundation-only 核心（可 macOS 跑 swift test）
      Transport/ Auth/ Sessions/ Messages/ Events/ Capabilities/
      Automations/ Voice/ Attachments/ Notifications/ Localization/
    NexusHermesKitUI/        # SwiftUI/iOS（依赖 NexusHermesKit + NexusCore 的设计组件，或自包含 token）
      ...
  Tests/
    NexusHermesKitTests/     # XCTest
  README.md
```

- `Package.swift`：`swift-tools-version:5.9`，`platforms: [.iOS(.v16), .macOS(.v13)]`，`swiftLanguageVersions: [.v5]`（与 `ios/NexusCore/Package.swift:1-17` 对齐）；核心 target 不依赖 `NexusCore`，便于单测。
- UI target 依赖关系两种方案：
  1. **推荐**：`NexusHermesKitUI` 只依赖 `NexusHermesKit`，自己携带少量 design token 或由 App 注入闭包；完全不依赖 `NexusCore`。`NexusCore` 不引用 UI，`ios/App` 引用 `NexusCore` + `NexusHermesKit` + `NexusHermesKitUI`。需要把 `RootView`/`MainTabs` 从 `NexusCore` 移到 `ios/App`（或新壳 target），否则 `NexusCore` 无法引用新 UI。
  2. **过渡**：`NexusHermesKitUI` 依赖 `NexusCore` 的 public `DesignSystem`/`SharedViews`；但 `NexusCore` 不得再依赖 `NexusHermesKitUI`，Hermes Tab 由 App 层组装。此方案改动小但要求 `RootView` 拆出。
- 关键风险：`DesignSystem` 的组件是 `public`（如 `StatusPill`/`ErrorBanner`/`MarkdownText`/`ChatMessageBubble`），可跨包用；但 `HermesChatView`、`DotView`、`ChatRootView` 是 internal，跨包必须复制或提升可见性。`Models.swift` 的公开模型（`ChatMessage`、`SessionItem`、`StreamEvent`）可先被核心包复用，长期应把模型迁入 `NexusHermesKit` 并在 `NexusCore` 留 typealias/适配。

### 2.2 `ios/project.yml` 最小改动（M2，核心先行）

```yaml
packages:
  NexusCore:
    path: NexusCore
  NexusHermesKit:
    path: Modules/NexusHermesKit

targets:
  Nexus:
    dependencies:
      - package: NexusCore
        product: NexusCore
      - package: NexusHermesKit
        product: NexusHermesKit
```

M4 接 UI 后追加：

```yaml
      - package: NexusHermesKit
        product: NexusHermesKitUI
```

注意：
- XcodeGen 对包内 target 的产品名必须与 `Package.swift` `products` 一致；本地包路径相对于 `ios/`（`project.yml` 所在目录）。
- 若 UI target 依赖 `NexusCore`，SPM 不会形成循环，除非 `NexusCore` 的 `Package.swift` 又依赖 `NexusHermesKitUI`；必须保持单向。
- 资源（String Catalog）在 `Package.swift` 用 `resources: [.process("Localization")]` 显式声明，并在 `Package.defaultLocalization` 设置默认语言；XcodeGen 生成的 app 需确认资源被拷贝。CI 的 `xcodegen generate` 会重新生成工程，勿手改 `Nexus.xcodeproj`。
- 现有无测试 target；若用 Xcode 模拟器测试，需在 `project.yml` 增加 `NexusTests`/`NexusUITests`（或改用 SwiftPM `swift test`，不需要改 Xcode 工程）。建议优先 SwiftPM 测试，UI 测试作为独立里程碑。

## 3. 依赖顺序与集成步骤

1. **契约冻结（M1/M2）**：先定 `HermesEvent`、`TurnState`、`SessionStore` API、`MessageStore` 合并规则。所有模块只依赖这些协议，不依赖旧 `AppModel` 字段。
2. **核心库落地**：Transport/Auth/Events 先写完并单测；旧 `APIClient` 通过适配器调用新 Transport（可先双写日志对比，不上线）。
3. **状态迁移**：Sessions/Messages 接入 `AppModel+Chat`/`AppModel+Dot` 的发送/切换/刷新路径；旧的 `messages[agent]`/`streaming[agent]` 逐步改为 store 视图，保留旧 UI 渲染。此步必须修掉：切会话串写、重复发送、错误吞掉、工具 failed 文案。
4. **UI 迁移**：新 `HermesChatView`/`HermesDotView` 上线（先灰度/开关），旧视图保留一版；切换 `RootView` 壳若需要，单独 PR。
5. **能力补齐**：Capabilities/Automations/Voice/Attachments/Notifications 按优先级（Capabilities → Attachments 增强 → TTS → Automations → Notifications）。
6. **本地化与清理**：首期只抽 Hermes 模块文案；全局迁移另立任务，避免一次 diff 过大。

## 4. 建议所有权与文件冲突规则

| 阶段 | 主责 | 专属写入路径 | 说明 |
|---|---|---|---|
| 基础（A） | 工程师 A | `ios/Modules/NexusHermesKit/Sources/NexusHermesKit/{Transport,Auth,Events}/**`；`ios/NexusCore/Sources/NexusCore/APIClient.swift`；`ios/NexusCore/Package.swift` | 先交契约与单测；不碰 `ChatView`/`DotView` |
| 状态（B） | 工程师 B | `Sessions/**`、`Messages/**`；`AppModel+Chat.swift`、`AppModel+Dot.swift`（会话/发送段） | 依赖 A；不碰 UI 文件；需与 A 约定事件类型 |
| 能力（C） | 工程师 C | `Capabilities/**`、`Automations/**`、`Voice/**`、`Attachments/**`、`Notifications/**` | 只新增模块文件；`ProvidersView` 小改需 A 知会 |
| 视图（D） | 工程师 D | `NexusHermesKitUI/**`；`ChatView.swift:596-898`、`DotView.swift`、`RootView.swift`（迁移时） | 依赖 B 的 store、A 的事件；避免与 B 同时改 `ChatView` |
| 测试/CI（E） | 工程师 E | `NexusHermesKit/Tests/**`；`.github/workflows/ios-unsigned-ipa.yml`；`ios/project.yml`；`NexusSelfTest/main.swift`（版本/断言） | 与 A/B/C 约定可测边界；CI 变更需一次合入 |
| 冲突热点 | 单一 owner | `AppModel.swift`、`Models.swift`、`project.yml`、workflow、`releases/*` | `AppModel.swift` 的 `refreshAll`/`eventLoop`/`onForeground` 由 A 或集成 owner 统一改；`Models.swift` 大杂烩建议按模块拆分，但拆分 PR 单独做 |

合并顺序建议：A（含被 B 依赖的契约）→ B → C ∥ D（C/D 只写新文件时可并行）→ E；每个阶段先跑 SwiftPM 测试再合并。

## 5. 版本策略落地清单（与主报告 §5 对应）

- HEAD 事实：`ios/project.yml:25-26,43-44` = 0.4.0/5；`AppModel.swift:147` = 0.4.0；`NexusSelfTest/main.swift:103` 断言 0.4.0；`ios/build-unsigned-ipa.sh:6` 默认 0.3.2。
- 发布事实：主工作树未提交 `releases/version.json` = 0.6.1/11（2026-12-24T16:36:30Z，SHA `226c4a94…`）；无 `v0.6.1` tag；无提交的 0.6.1 `project.yml`。
- 建议：
  1. 不在 `master` 上改；不把主工作树的 `releases/*`、`results/*` 带入专项提交。
  2. 下一版本采用 **0.7.0 (build 12)**；修改 `project.yml` 四处版本字段、`AppModel.appVersion`、`NexusSelfTest` 版本断言；`build-unsigned-ipa.sh` 改为从 `project.yml` 读取/强制参数。
  3. CI guard 校验 `inputs.version == project.yml` 版本与构建号（或至少校验生成后的 Info.plist 与输入一致，并拒绝未知版本）；保留 `v*` tag 触发规则。
  4. 发布元数据只在发布 PR/用户确认后更新，记录 IPA SHA、构建号、发布说明；保留 0.6.1 历史条目，不覆盖。
  5. 若 M3 发现 0.6.1 源码工作树，先合并/对比再定版本，避免重复实现。

## 6. 验收映射（M3/M4 可核对）

| 问题/缺口 | 验收证据（测试/行为） | 对应模块 |
|---|---|---|
| 切会话/新建/切引擎不丢任务 | 自动化 reducer/store 测试：streaming 中切换 session，旧 session 最终有回复且新 session 无误写；真机手测 | Sessions/Messages/Events |
| 不重复消息 | 双发/前台上报/完成后立刻再发用例：`clientMessageId` 去重、服务端消息 ID 合并 | Messages |
| 断线提示有意义 | 断开 SSE 后显示可重试错误而非“⚠️ 正在连接…”；错误后 done 不吞错；停止 409 有提示 | Transport/Events/Views |
| 执行中不显示离线 | `running` 由 task/turn 事件驱动；健康探测失败不覆盖运行态；有测试覆盖 | Sessions/Events/Views |
| 有过程展示 | 工具步骤时间线显示 name/phase/摘要/耗时；历史 activities 可回看 | Events/Views |
| 无假进度 | failed 显示失败；不显示无依据百分比/“完成”；等待确认有独立状态与入口（若协议支持） | Events/Messages |
| 键盘不遮挡 | 模拟器/真机：小屏、多行输入、键盘弹出、发送后滚动到底 | Views |
| 能力补齐 | Capabilities/Automations/Voice 接口测试（fixture/403/409/503/429）与 UI 冒烟 | Capabilities 等 |
| 版本一致 | CI guard + 构建产物 Info.plist + `AppModel.appVersion` 一致 | E |

---

*文档版本：2026-12-25；审计基线 `4cb9371`；详见面板主报告与 `TEST-PLAN.md`。*

## 7. 交付记录

- 首笔研究文档提交：`ce8439a`（`docs(hermes-ios): 审计现有 iOS 架构与旧 Hermes 入口，输出模块映射与测试接入建议`），包含 `AUDIT-REPORT.md`、`MODULE-MAP.md`、`TEST-PLAN.md`。
- 本记录追加提交的 SHA 见最终交付消息（git log 可复核）；未修改任何现有源码/构建文件/发布元数据。
