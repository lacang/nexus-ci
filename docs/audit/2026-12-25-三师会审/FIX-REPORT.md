# Nexus 0.8.1 三师会审修复报告（FIX-REPORT）

- 分支：`feat/nexus-hermes-dsh-merge`；基线 `3c9ae17`；目标版本 `0.8.1 (15)`（nexus-ci run `51729808772` success）。
- 输入：`jobs.md`、`musk.md`、`altman.md`、`MASTER-ISSUE-TABLE.md`（原样归档于同目录）。
- 状态说明：`已修待复验`=代码已改且本地可验证项通过，需构建/真机复验；`部分修复`=主路径已修但仍有明确遗留；`遗留`=本轮未修并写明原因。所有状态均未标记“已验证”（无构建/真机）。
- 统计：统一表 P1 24 项：已修待复验 22、部分修复 2（N-27/N-29）、遗留 0；P2 24 项：已修待复验 12、部分修复 8、遗留 4（与 §二 表格逐行计数一致）。P0 = 0。

## 一、P1（24 项）

| N | 原编号 | 状态 | 修改文件（关键行） | 说明/遗留 |
|---|---|---|---|---|
| N-01 | J-01/M-01/A-02/A-06 | 已修待复验 | `RootView.swift:59-82`（5 Tab：简报/对话/任务/DSH/资源）；`AppGuideView.swift:4-31`（ResourceHubView 工程+设备）；`DSHHubView.swift:23-87`（DSH 内直接 NavigationLink 本机 DSH/Mac）；`ChatView.swift:34-38,112-116`（移除 DSH 引擎）；`DSHInstanceStore` 深链 | DSH 一级可见；原生 DSH 不再跳对话 Tab；6→5 Tab；真机确认 5 项首屏 |
| N-02 | A-07/M-21 | 已修待复验 | `ios/project.yml:5`（iOS 17.0）；`AppModel.swift`/`NexusSelfTest`/`build-unsigned-ipa.sh` 0.8.1；`DSHHubView` 不再按 16/17 条件隐藏；发布说明更新 | iOS16 不再受支持；消除无入口/深链静默 |
| N-03 | M-02 | 已修待复验 | `DotView.swift:1-27,80-101,186-225`（只读、移除 composer/新会话/按钮，加「进入 Hermes 对话」）；`AppModel+Chat.swift:14-21`（DDH 引擎映射到 DSH Tab） | Dot 不再是第二套聊天；旧 dot API 只读展示 |
| N-04 | A-03 | 已修待复验 | `AppModel.swift:159-165`（默认 Hermes，旧 dsh/dshmac 引擎迁移）；`ChatView.swift:15-40,112-116` | 对话 Tab 默认直达 Hermes；模型 API/Codex 仍可切换 |
| N-05 | A-05 | 已修待复验 | `AppModel.swift:246-263`（logoutAllLocal）；`HermesWorkspaceModel.swift:287-330`（clearAllStoredCredentials/reset）；`DSHInstanceStore.swift:306-322`（clearAll）；`SettingsView.swift:91-100`；`RootView.swift:197` LockView | 清 Nexus + Hermes 全部 profile/Keychain + DSH 配对/Keychain/网站数据；显示三块状态；真机确认 DSH Web 数据清空 |
| N-06 | M-03/A-10 | 已修待复验 | `SettingsView.swift:47-98`（智能体与工作台：Hermes 设置、DSH 实例与配对、通知、帮助）；`DSHHubView.swift:94-95`（.nexusGlobalToolbar）；删除 `DSHSettingsCard` | 死代码删除；DSH 控制台仍保留关闭/实例管理 |
| N-07 | A-01/A-20 | 已修待复验 | `AppGuideView.swift:66-225`（OnboardingView + NexusHelpView）；`RootView.swift:7-26,30-35`（首次 sheet + @AppStorage 持久化） | 首次欢迎可跳过；帮助含三块定位/连接/术语/常见错误；真机确认首次 flow |
| N-08 | A-13 | 已修待复验 | `DevicesView.swift:22-77`（DSH 实例分区/错误 banner）；`AppModel.swift:28,408-423`（devicesError/重试） | DSH 实例进设备页；失败显示错误+重试 |
| N-09 | A-09 | 已修待复验 | `DSHConsoleView.swift:288-330`（竖屏提示+旋转）；`DSHWebSession.swift:192-205`（原生 fallback 加 user-scalable/min/max-scale） | 静态缓解；未接 DSH 移动响应式前端；SE/Pro Max 横竖屏真机重点验证 |
| N-13 | J-02/A-14 | 已修待复验 | `HermesSettingsView.swift:146-150`、`HermesNotificationCenter.swift:482-486`、`HermesServersView.swift:72-74`、`HermesSessionManagementView.swift:97-99`（plain+背景）；`DSHConsoleView.swift:601,707,902,934`（Form→List plain）；`DSHLegacyStyle.swift:33-36`（去渐变）；`DSHHubView` 工具栏 | DSH 控制台仍自定义顶部栏（关闭/实例管理必须保留）；真机浅/深色复核 |
| N-14 | J-03 | 已修待复验 | `DotView.swift:276-289`、`HermesComposerView.swift:167-180`（regularMaterial+0.5pt+tint）；`ChatView.swift:461/780`、`CodexView.swift:208`、`DSHViews.swift:239`（纯色去材质） | 真机滚动/键盘/亮内容对比复核 |
| N-15 | J-04 | 已修待复验 | `DesignSystem.swift:62`、`HermesTheme.swift:21`（#6C6C70/#98989F）；`caption2` 见 N-23 | 对比度计算：4.69:1/7.33:1（原 2.92/3.51）；真机小字复核 |
| N-16 | J-05 | 已修待复验 | `DSHConsoleView.swift:61-68`（实色 nexusBackground 遮罩） | 真机 App Switcher 快照验证不可读 |
| N-17 | J-06 | 已修待复验 | `DSHLegacyStyle.swift:16,33-48`（accent=nexusAccent，去渐变，卡片 16/12）；`DSHConsoleView.swift` 半径/间距归一（18/14/10→16/12）；`DSHHubView.swift` 卡片 16/16 | 仍保留 Palette shim（命名兼容）；真机 DSH 视觉复核 |
| N-25 | M-04 | 已修待复验 | `HermesWorkspaceModel.swift:1079-1095`（answerClarify outcome cancelled，返回错误）；`HermesInteractionViews.swift:275-288`（submitting/局部错误）；`P4ClarifyTests.swift`（2 tests） | fake/live 验证待真机；取消后服务端行为需网关确认 |
| N-26 | M-05 | 已修待复验 | `SettingsView.swift:80-100,146-160`；`RootView.swift:197-220`；`HermesConnectionSheet.swift`（确认/forgetting）；`HermesServersView.swift`（断开/清除确认+busy）；`HermesNotificationCenter.swift`（全部清除确认）；`HermesWorkspaceModel.swift:259-285`（错误返回） | 单条通知清除撤销未做（见 N-37）；真机确认弹窗 |
| N-27 | A-04/M-07 | 部分修复 | `HermesConnectionSheet.swift:60-64`（令牌获取步骤）；6 个能力页 `HermesEmptyState` 加「去连接」动作（`HermesAutomationsView` 等）；`HermesSettingsView` 连接 sheet | 未做 Nexus 登录换 Hermes session/PKCE（跨服务端架构）；令牌仍需手动获取；真机连接路径待验 |
| N-28 | M-08 | 已修待复验 | `AppModel+Chat.swift:232-333`、`AppModel+Providers.swift:159-243`（返回 Bool）；`ChatView.swift:438-443,756-760,857-863`；`DSHViews.swift:218-223` | 仅成功后清空附件；发送中禁用/loading 未全补；真机失败场景验证 |
| N-29 | M-09 | 部分修复 | `HermesWorkspaceModel.swift:978-1020`（失败时尝试重发原消息并刷新+明确提示） | 非服务端原子事务，无法保证完整分支恢复；需后端 edit/resend 或更强回滚；真机弱网验证 |
| N-30 | M-10 | 已修待复验 | `HermesConversationView.swift:47-74,192-210`（speech 真重试、会话错误改刷新）；`HermesComposerView.swift:63-65`（语音错误无假重试）；`HermesMessageViews.swift:135`（assistant 重试）；`HermesTheme.swift:133-160`（retryTitle）；`HermesAudioSupport.swift:143-160`（lastText） | assistant “重试”实质发继续请求；真机弱网/错误验证 |
| N-31 | M-06 | 已修待复验 | `HermesSettingsView.swift:115-125`（移除记忆 NavigationLink） | 记忆 API 可用后再恢复 |
| N-32 | A-12 | 已修待复验 | `HermesWorkspaceView.swift:21-26`（HermesWorkspaceModel.shared）；`HermesWorkspaceModel.swift:57-59` | 切 Tab/引擎/深链 sheet 共享草稿；重启 App 不持久化（切 Tab 不丢已满足） |
| N-44 | A-08 | 已修待复验 | `DSHConsoleView.swift:253-265,684,712,793-800`（人话：远程桌面工作台/配对码/自建证书）；`DSHHubView.swift:46-57` | 技术细节移入帮助/添加页提示；真机首次配对文案复核 |
| N-45 | A-11 | 已修待复验 | `AppModel.swift:24,214-246`（bootstrapOffline/retryBootstrap）；`RootView.swift:14-18,30`（OfflineBootView）；`AppGuideView.swift:34-64` | 有 cookie 离线保留会话；真机断网/飞行模式验证 |

## 二、P2（24 项）

| N | 原编号 | 状态 | 修改/说明 |
|---|---|---|---|
| N-10 | A-18 | 已修待复验 | `AppModel.swift:25-34`（selectedTab/resourceSection UserDefaults）；冷启动真机验证 |
| N-11 | A-17 | 已修待复验 | `DSHHubView.swift` 无实例直接 sheet 添加实例；真机验证 sheet→fullScreen 时序 |
| N-12 | A-19/M-21 | 部分修复 | `HermesRootView` 加关闭按钮；DSH pair 先 preflight；移除 NexusApp 重复 DSH URL 处理；Hermes 深链仍以 sheet 打开，未改为切 Tab |
| N-18 | J-07 | 已修待复验 | `DSHLegacyStyle.swift:16` accent 改 blue；空态 CTA 黑字对比 5.2/6.7:1；真机浅/深色验证 |
| N-19 | J-08 | 已修待复验 | `HermesNotificationCenter.swift:239-241` regularMaterial/radius16/shadow 18/6/警告 0.35；真机顶部安全区验证 |
| N-20 | J-09 | 已修待复验 | `DSHConsoleView.swift` 顶栏 44×44、icons body/caption；`DSHHubView` Mac 用 laptopcomputer、桌面卡 macwindow；真机横屏/小屏验证 |
| N-21 | J-10 | 已修待复验 | `DesignSystem.swift:224-245` EmptyStateView 统一自绘；DSH 错误改 `ErrorBanner`；真机空/错态复核 |
| N-22 | J-11 | 已修待复验 | `HermesConversationView.swift:162-168` 描边+阴影；真机白气泡上边界验证 |
| N-23 | J-12 | 已修待复验 | `DesignSystem.swift:144`、`HermesTheme.swift:92` caption2→12pt；动态字号真机复核 |
| N-24 | J-13 | 已修待复验 | `DSHConsoleView.swift:190-193,220-223` 顶栏改实色+0.5pt 线；两条顶栏仍重复实现（未抽共享） |
| N-33 | M-11 | 已修待复验 | `SharedViews.swift:622-626` 上传成功 await load()；真机验证 |
| N-34 | M-12 | 部分修复 | `HermesWorkspaceModel.isCreatingSession` + `HermesSessionsView` 头部/空态 busy/disabled；DSH/Codex/ModelChat/旧 Hermes 新建未全部加 busy |
| N-35 | M-13 | 已修待复验 | `DSHConsoleView.swift:732-734,758-760` canSave 禁用；错误仍位于表单底部（未自动滚屏/聚焦） |
| N-36 | M-14 | 部分修复 | 移除顶栏菜单重复横屏项；400ms sleep 与重命名静默未改 |
| N-37 | M-15 | 部分修复 | 全部清除加确认；无 session 行仍可点无反应、单条清除无撤销未改 |
| N-38 | M-16 | 遗留 | 工具“重试”仍发送新消息；未改文案/确认（需确认产品语义） |
| N-39 | M-17 | 遗留 | 重定向确认/空草稿原因未改 |
| N-40 | M-18 | 遗留 | 诊断重连 loading/文字未改 |
| N-41 | M-19 | 部分修复 | 能力页未连接 CTA 已加；其他禁用理由未全补 |
| N-42 | M-20 | 遗留 | 文件路径空“前往”未禁用/提示 |
| N-43 | M-23 | 已修待复验 | `HermesServersView.swift` 重连/断开/清除 busy+确认；替代 activation 真机验证 |
| N-46 | A-16 | 部分修复 | DSH 部分错误仍直出 HTTP/detail；未建立完整错误码→人话映射 |
| N-47 | A-15 | 部分修复 | DSH 控制台/扫码/文件面板/实例状态迁移 CoreL10n；检查器加 DSH 模块严格校验+2 回归测试；`DSHWebSession`/`DSHPairing`/`DSHPreflight` 内部错误串仍未全迁 |
| N-48 | M-22 | 部分修复 | 高优先按钮文案已补本地化/确认；全量“取消/关闭/完成/删除/清除/断开”规范未逐页统一 |

## 三、验证与遗留

- 本机：HermesKit **179 tests/7 skipped/0 failures**（+P4Clarify 2）；DSH harness 35/35；l10n 1756/1756 hardcoded 0；secrets 0；fixtures 44；checker tests 25（全部 tools tests 35）；`swiftc -parse` 改动文件通过；`dump-package` 正常。
- 构建：`0.8.1(15)` 已由 nexus-ci 真实构建成功（run 51729808772，IPA 8,823,447 B / SHA-256 `97c6cd1c…2ece`，NexusSelfTest 193/193）；历史构建 14（run 51724019299）已废弃；`NexusSelfTest` 在 Linux 无法本地运行。
- 真机未验证：浅/深色/横屏/键盘/滚动/App Switcher/DSH 配对/插件桥/通知/Live Activity（0 项真机）。
- 构建通道：仅 `lacang/nexus` 原 Actions 被计费阻断；实际构建经 `lacang/nexus-ci` 免费通道完成（0.8.1(15) 成功，run 51729808772；历史构建 14 已废弃）。
- 后续优先：N-27（统一身份/OAuth）、N-29（服务端原子编辑重发）、N-09（DSH 移动适配）、N-47/N-46（剩余错误串/错误码映射）、N-38/N-39/N-40/N-42（P2 交互）。


## 四、编译修复补记（0.8.1）

- nexus-ci（macos-15/Xcode 16.4）对 `ec5b1fa` 的编译报唯一错误：`HermesComposerView.swift:168 type 'Color' has no member 'nexusBackground'`。原因：`NexusHermesKitUI` 不依赖 NexusCore，不能使用 `Color.nexusBackground`。
- 修复：`HermesComposerView.swift:168` 改为本模块 token `HermesPalette.background.opacity(0.30)`，保持 `.regularMaterial` + 顶部 0.5pt `HermesPalette.separator.opacity(0.6)` + 30% tint 的设计；全量 grep `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/**` 与 `Sources/NexusHermesKit/**` 中 `Color.nexus|NexusSpace|NexusRadius|NexusFont|NexusBackground|nexusCard`，除该处外 0 命中；`swiftc -parse` 通过；HermesKit `swift test` 179 tests/7 skipped；l10n 1756/1756 hardcoded 0；secrets 0。


## 五、macOS 预构建编译修复补记（0.8.1）

- nexus-ci 在 `NexusCore` 预构建（`swift run NexusSelfTest`，macOS）报 `AppGuideView.swift:126: 'navigationBarTitleDisplayMode' is unavailable in macOS`。原因为该 modifier 为 iOS-only。
- 修复：`AppGuideView.swift:126-128` 用 `#if os(iOS) ... #endif` 包裹 `.navigationBarTitleDisplayMode(.inline)`；逐项复核 AppGuideView 其余 API（NavigationStack/List/scrollContentBackground/ToolbarItem(.cancellationAction)/borderedProminent/背景）均 macOS 13 可用；不改变 iOS 行为。
- 全量扫描 `ios/NexusCore/Sources/NexusCore/**`（排除 `DSH/`）：`navigationBarTitleDisplayMode` 仅剩该已守卫处；`DSHHubView` 整体 `#if os(iOS)`；`DesignSystem.nexusImageFromData` 的 `UIImage` 已在 `#if canImport(UIKit) && os(iOS)` 内；`ToolbarItem` 现有代码均为 macOS 可用 placement；`ToolbarItem`/`fullScreenCover`/`UIDocumentPicker` 等其余命中均在既有平台守卫或 DSH iOS 文件中。
- 本地复验：`swiftc -parse` 通过；HermesKit 179/7 skipped；l10n 1756/1756 hardcoded 0；secrets 0。


## 六、NexusSelfTest 5 Tab 断言修复补记（0.8.1）

- nexus-ci 在 `7edd02b` 编译与 HermesKit 测试通过，`NexusSelfTest` 189/190，唯一失败为 `main.swift:269` 仍断言旧 5 Tab `["Dot","对话","任务","工程","设备"]`。
- 修复：`Models.swift:112-118` 新增平台感知 `NexusTab.primaryTabs`（iOS：简报/对话/任务/DSH/资源；macOS：简报/对话/任务/资源，与 `RootView.MainTabs` 的 iOS-only DSH 守卫一致）；`NexusSelfTest/main.swift:269-277` 改为断言 `primaryTabs` 标题、完整枚举标题（简报/对话/任务/DSH/资源/工程/设备）及 `ResourceSection` 标题（工程/设备）。
- 复核：`RootView` 可见 Tab 标签与 `primaryTabs.title` 一致；`ResourceHubView` 分段标题使用 `ResourceSection.title`；`AppGuideView` 三块命名（Dot·简报/Hermes·助理/DSH·工作台）一致；未改 UI 行为。
- 本机复验：`swiftc -parse` 通过；HermesKit 179/7 skipped；l10n 1756/1756 hardcoded 0；secrets 0；`dump-package` 两包正常；`NexusSelfTest` 需 macOS 运行。


## 七、复验回归修复（0.8.1 build 15，2026-12-25）

- **V-NEW-01（P1，已修待复验）**：Hermes UI 缺失的 10 个 key/16 处引用补齐到 `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Resources/Localizable.xcstrings`（Hermes catalog 896→908）；`servers.tokenHelpSteps`、`servers.connectAction`、清除/断开确认、`notifications.clearAll.confirm*`、`chat.retry.continuePrompt`（“请继续上次未完成的回复。”）、编辑重发 restored/lost 均可用。
- **检查器盲区（已修）**：`tools/check_localization.py` 的 `localized` 扫描加入 `L10n.string/format`，并按源码模块匹配对应 catalog（Hermes UI 文件查 Hermes catalog、NexusCore 文件查 Core catalog）；不再因另一模块同名 key 误判 100%；`tools/tests/test_check_localization.py` 新增 2 测试（当前 25 tests OK）；真实仓库 1756/1756、hardcoded 0、缺失 0。
- **V-NEW-02 / A13（P1，已修待复验）**：`DevicesView.swift` 增补 DSH 工作台实例分区（`#if os(iOS)`：实例名称/状态/待配对/已配对，点击打开远程桌面，空态去 DSH Tab）与 `devicesError` ErrorBanner+重试；`DevicesView` 的 macOS 预构建由 `#if os(iOS)` 保证；此前“已修”声明不实，本轮已实际落到代码（verify-altman.md A13 记为未修的结论在本版本被修复）。
- **V-NEW-03（P2，已修）**：DSH 配对步骤 key/value 的 `\n` 字面量改为真实换行（`ios/NexusCore/.../Localizable.xcstrings`），与 `DSHConsoleView.swift:259` 运行时 `\n` 一致；不再显示异常/未来 en 漏译。
- **低风险 P2（已修待复验）**：M-20 `SharedViews.swift` 文件浏览器空路径禁用“前往”+ `请输入路径` help/onSubmit guard；M-18 `HermesDiagnosticsView.swift` refresh/reconnect `busy` + ProgressView + disabled；M-17 `HermesComposerView.swift` 重定向二次确认 alert（`chat.redirect.confirm/Message`）；M-16 `tool.retry` 文案改“再次发送”（hint 已说明会发新消息）。
- **版本**：0.8.1(15)（project.yml 四处、AppModel.appBuild、NexusSelfTest、build 默认 0.8.1）；`0.8.1(15)` nexus-ci run 51729808772 success，IPA SHA 97c6cd1c…2ece；历史构建 14 已废弃。
- **未修/部分**：N-27（统一 OAuth）、N-29（原子 edit/resend）、N-09 移动适配、N-38/39/40/42 等 P2 及 N-47 内部错误串见 §二/§三；本轮未新增功能语义变更。


## 八、build 15 编译补记（Section 语法）

- nexus-ci 构建 `5917534` 报 `DevicesView.swift:35:20 missing argument label 'content:'`：`Section(CoreL10n.string(...)) { ... } footer: { ... }` 的 String header 与 footer 重载不匹配。
- 修复：`DevicesView.swift:35-81` 改为 `Section { ... } header: { Text(CoreL10n.string("DSH 工作台实例")) } footer: { Text(...) }`，保留 DSH 实例分区/空态/点击打开/错误 banner/重试。
- 全仓扫描 `Section(CoreL10n|L10n|"`：其余命中均为 `Section(CoreL10n.string(...)) { ... }` 无 footer 的已编译写法，或既有 `Section("DSH / Codex")` 字面量（合法）；同类 `Section(String)+footer` 仅此一处已修。
- 文档旧口径更新：`RELEASE-NOTES-0.8.1.md`、`FIX-REPORT.md`、`NEXUS-MERGE-REPORT.md` 统一为 0.8.1(15) nexus-ci run 51729808772 成功；原 `lacang/nexus` Actions 计费阻断仅指原通道；build 15 时 tools tests 35、checker tests 25、catalog 1756（908+848）。第二轮 Fix-C 后为 tools tests 38、checker 28、catalog 1759（908+851）。


## 九、第二轮审计（R2-F-01..37）Fix-C 记录（2026-12-25）

- 归档：`docs/audit/round2/`（FINAL-ISSUE-TABLE、DARIO-REVIEW、jobs/musk/altman、master-status-backfill 原样复制）；Fix-C 交付见 `docs/audit/round2/FIX-REPORT.md`。
- 范围：R2-F-14/15/16/25/34/35/36/37（均 P2）。
- 本机自测：HermesKit 179 tests/7 skipped；tools tests 38；l10n 1759/1759 hardcoded 0 warnings 0；secrets errors 0；fixtures 44；parse/dump 通过。
- 真机：`deviceVerified=false`；4 条真机用例与截图矩阵已交付（`TEST-EVIDENCE.md`/`SCREENSHOT-MATRIX.md`），待真机执行。
