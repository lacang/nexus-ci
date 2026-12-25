# 0.8.1 第一轮 48 条最终状态回填（round2 同步副本）

> 来源与权威：本文件为 `/opt/data/nexus-audit-reports/MASTER-ISSUE-TABLE.md` §3 状态列与 §8 的同步摘要；**如与主表不一致，以 MASTER-ISSUE-TABLE.md 为准**。

- 回填日期：2026-12-25；当前代码 HEAD `6814539d3c7e131d9b25a22751ce38ec794686cc`（docs-only；IPA 代码提交 `9e155bc71b68fdbd34d7de7032a6e513ccd5ff67`，0.8.1(15)）；构建 nexus-ci run `51729808772` attempt 1 success；IPA 8,823,447 bytes / SHA-256 `97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`；`NexusSelfTest 193/193`、`swift test 179/7 skipped`、catalog Core 848 + UI 908 = 1756 keys；预发布 `hermeskit-0.8.1-rc2`。
- 口径：`已验证` = 静态代码/单测/本地化/构建证据成立（未真机）；`待真机（静态已达标）` = verify 报告明确仅余真机视觉/交互确认；`部分修复` = 主路径已改但有明确缺口；`未通过` = 未实施/失败。**真机 0 项已验收**，不把静态/构建当运行态通过。
- 依据：`verify-jobs.md`、`verify-musk.md`、`verify-altman.md`、`verify-altman-v2.md`、`docs/audit/2026-12-25-三师会审/{FIX-REPORT,VERIFICATION,DELIVERY}.md`、当前代码与 build15 产物。

## 1. 统计

| 严重度 | 条数 | 已验证 | 部分修复 | 待真机（静态已达标） | 未通过 |
|---|---:|---:|---:|---:|---:|
| P0 | 0 | 0 | 0 | 0 | 0 |
| P1 | 24 | 15 | 7 | 2 | 0 |
| P2 | 24 | 7 | 15 | 2 | 0 |
| **合计** | **48** | **22** | **22** | **4** | **0** |

按原始报告归并核对：J 13 = 已验证 5 / 待真机 4 / 部分 4；M 23 = 已验证 12 / 部分 11；A 20 = 已验证 12 / 部分 8（A13 由 build15 改判已验证；无未通过）。

## 2. 逐条状态（48 条）

| 编号 | 原编号 | 严重度 | 最终状态 | 证据/缺口摘要 |
|---|---|---|---|---|
| **N-01** | J-01 / M-01 / A-02 / A-06 | P1 | **已验证** | verify-jobs J-01、verify-musk M-01、verify-altman A02/A06；`RootView.swift:55-81`（5 Tab：简报/对话/任务/DSH/资源）、`Models.swift:112-118`（primaryTabs）、`DSHHubView.swift:23-60`（DSH 内直达本机/Mac）、`NexusSelfTest:269-277`；build15 run 51729808772 success；真机首屏未验收 |
| **N-02** | A-07 / M-21 | P1 | **已验证** | verify-altman A07；`ios/project.yml:5` deploymentTarget iOS 17.0、`project.yml` 版本 0.8.1(15)；DSHHubView 不再按 16/17 隐藏；build15 IPA `MinimumOSVersion=17.0`；发布说明/交付文档更新；深链残留 P2（Hermes 仍 sheet、DSH 会话深链 V-NEW-04）记入 N-12；真机未验收 |
| **N-03** | M-02 | P1 | **已验证** | verify-musk M-02；`DotView.swift:1-27,80-101,186-225`（只读、无 composer/新会话、进入 Hermes 对话）、`AppModel+Chat.swift:14-21`（旧 dsh 引擎映射 DSH Tab）；build15 success；真机未验收 |
| **N-04** | A-03 | P1 | **已验证** | verify-altman A03；`AppModel.swift:167-172`（默认 .hermes、旧 dsh/dshmac 迁移）、`ChatView.swift:22-40,111-114`（引擎选择器）、`DotView.swift:207-215`；build15 success；真机未验收 |
| **N-05** | A-05 | P1 | **已验证** | verify-altman A05；`AppModel.swift:248-263`（logoutAllLocal）、`HermesWorkspaceModel.swift:287-326`（clearAllStoredCredentials/reset）、`DSHInstanceStore.swift:305-317`（clearAll）、`SettingsView.swift:117-123,136-195`；确认弹窗与 DSH 网站数据清理真机待验；verify-altman-v2 §5 记 `clearAllStoredCredentials` 仍 try? 为 P2 残留 |
| **N-06** | M-03 / A-10 | P1 | **部分修复** | verify-musk M-03 + verify-altman A10；`SettingsView.swift:92-113`（智能体与工作台/帮助）、`DSHHubView.swift:94-95`、删除 DSHSettingsCard；缺：无主题/外观设置（A10 partial）、Hermes 自定义 header 仍保留；真机弹层未验收 |
| **N-07** | A-01 / A-20 | P1 | **已验证** | verify-altman A01/A20；`AppGuideView.swift:66-225`（OnboardingView + NexusHelpView）、`RootView.swift:7-26,28-39`（@AppStorage onboarding.seen.v1）；build15 success；真机首次登录/跳过/滚动未验收 |
| **N-08** | A-13 | P1 | **已验证** | verify-altman-v2 V-NEW-02/A13；`DevicesView.swift:22-78`（devicesError ErrorBanner+重试、DSH 工作台实例分区/空态前往 DSH/点击打开远程桌面）、`AppModel.swift:433-443`；build15 run 51729808772 success、NexusSelfTest 193/193；真机分区/错误重试未验收（build14 曾未修，v2 曾判 A13 未修；build15 已兑现，按当前代码裁决） |
| **N-09** | A-09 | P1 | **部分修复** | verify-altman A09；`DSHConsoleView.swift:288-330`（竖屏提示+旋转）、`DSHWebSession.swift:192-205`（视口 user-scalable/min/max-scale）；缺：核心仍是 1280px stock 桌面，未接 DSH 移动响应式布局；SE/Pro Max 真机未验收 |
| **N-10** | A-18 | P2 | **已验证** | verify-altman A18；`AppModel.swift:30-31,181-182`（selectedTab/resourceSection UserDefaults 持久化/恢复）；冷启动恢复真机未验收；build15 success |
| **N-11** | A-17 | P2 | **已验证** | verify-altman A17；`DSHHubView.swift:58-60,96-104`（无实例直接打开 DSHAddInstanceView）；真机 sheet→fullScreen 时序未验收；build15 success |
| **N-12** | A-19 / M-21 | P2 | **部分修复** | verify-altman A19 + verify-musk M-21 + verify-altman-v2 V-NEW-04；已修：HermesRootView 加关闭按钮、DSH pair 深链先 preflight、移除 NexusApp 重复 DSH URL 处理；缺：Hermes 深链仍以 sheet 而非切 Tab、DSH 会话深链/通知目标只切 DSH Tab 不恢复具体会话（V-NEW-04 仍开放）、双 onOpenURL 真机行为；真机未验收 |
| **N-13** | J-02 / A-14 | P1 | **部分修复** | verify-jobs J-02 + verify-altman A14；HermesSettingsView:141-143、HermesNotificationCenter:392-394、HermesServersView:86-88、HermesSessionManagementView:97-99（plain+背景）、DSHConsoleView:722-724,954-956（plain List+nexusBackground）、DSHLegacyStyle:33-36、DSHHubView:93-95；缺：Hermes 自定义 header 与 DSH 控制台自定义顶栏仍在（A14 partial；保留关闭/实例管理）；真机浅/深色未验收 |
| **N-14** | J-03 | P1 | **待真机（静态已达标）** | verify-jobs J-03；`HermesComposerView.swift:166-174`（.regularMaterial+0.5pt 分隔+30% tint）、`ChatView.swift:457,775`/`CodexView.swift:208`/`DSHViews.swift:239` sibling 纯色、`DotView.swift:227` 已去 composer；需真机滚动/键盘/亮内容对比；verify-jobs 新发现 tint 层在 material 之前（P2，待真机确认） |
| **N-15** | J-04 | P1 | **已验证** | verify-jobs J-04；`DesignSystem.swift:62`（#6C6C70/#98989F）、`HermesTheme.swift:21`；对比度计算浅 4.69:1/深 7.33:1、深 surface 5.94:1；build15 success；小字实际渲染真机未验收 |
| **N-16** | J-05 | P1 | **待真机（静态已达标）** | verify-jobs J-05；`DSHConsoleView.swift:61-70` 隐私遮罩改实色 `Color.nexusBackground`（非 ultraThinMaterial）；需真机 App Switcher 快照确认不可读；build15 success |
| **N-17** | J-06 | P1 | **部分修复** | verify-jobs J-06；`DSHLegacyStyle.swift:16,33-48`（accent=nexusAccent、去渐变、卡片 16/12）、DSHConsoleView 多处半径/内边距归一；缺：`Palette`/`nexusCard` shim 仍存在、`DSHConsoleView.swift:235,248,250,257` spacing 16/20/10 与 `:1008` spacing 3、`:157-158` 10/5、DSHHubView:128 与 DSHConsoleView:1023 padding 16 vs 12 未统一（P2 精修）；真机未验收 |
| **N-18** | J-07 | P2 | **已验证** | verify-jobs J-07；`DSHLegacyStyle.swift:16` accent #007AFF/#0A84FF、`DSHConsoleView.swift:264-274` 黑字用例；对比度黑 on #007AFF 5.23:1、黑 on #0A84FF 5.76:1；build15 success；浅/深色真机视觉未验收 |
| **N-19** | J-08 | P2 | **待真机（静态已达标）** | verify-jobs J-08；`HermesNotificationCenter.swift:238-241`（.regularMaterial+radius16+warning 0.35+shadow 0.12/18/6）、overlay :277-279；需真机浅/深色/顶部安全区/横幅叠层确认；build15 success |
| **N-20** | J-09 | P2 | **部分修复** | verify-jobs J-09；`DSHConsoleView.swift:129,167,172,176,180,572`（44×44 命中区）、DSHHubView:44（Mac laptopcomputer）、DSHConsoleView:1003（桌面 desktopcomputer）；缺：主顶栏关闭仍 .subheadline.weight(.semibold)（:127-128）而其余按钮 body（:184）/空态顶栏 body（:204），同栏权重未统一；真机未验收 |
| **N-21** | J-10 | P2 | **部分修复** | verify-jobs J-10；`DesignSystem.swift:224-241`（EmptyStateView 统一自绘）、`HermesTheme.swift:186-225`、DSHConsoleView:277-279,456-458,950（多数错误 ErrorBanner）；缺：DSH 添加页 saveError 仍 .caption 红字（:716-719）、空控制台仍 56pt 独立 hero（:227-284），未共享空态；真机未验收 |
| **N-22** | J-11 | P2 | **待真机（静态已达标）** | verify-jobs J-11；`HermesConversationView.swift:166-171`（1pt 描边+shadow 0.12/8/2）；需真机白气泡/浅色背景边界确认；build15 success |
| **N-23** | J-12 | P2 | **已验证** | verify-jobs J-12；`DesignSystem.swift:144`、`HermesTheme.swift:92`（caption2=12pt）；build15 success；动态字号/StatusPill 高度真机未验收 |
| **N-24** | J-13 | P2 | **部分修复** | verify-jobs J-13；`DSHConsoleView.swift:188-191,218-221`（实色 nexusBackground+0.5pt 线）；缺：`DSHConsoleTopBar` 与 `DSHConsoleEmptyTopBar` 仍为两个独立实现未抽共享；真机未验收 |
| **N-25** | M-04 | P1 | **已验证** | verify-musk M-04；`HermesWorkspaceModel.swift:1099-1111`（answerClarify outcome cancelled 返回错误）、`HermesInteractionViews.swift:275-289`（submitting/局部错误）、`P4ClarifyTests.swift`（2 tests）；build15 swift test 179/7 skipped 含 P4Clarify；live/真机取消后服务端行为未验收 |
| **N-26** | M-05 | P1 | **已验证** | verify-musk M-05；`SettingsView.swift:183`（清除本机连接确认）、`RootView.swift:187-226`、`HermesConnectionSheet.swift`（确认/forgetting）、`HermesServersView.swift:46-70,103-104`、`HermesNotificationCenter.swift:408-417`、`HermesWorkspaceModel.swift:259-285`（Keychain 错误返回）；build15 success；真机多 alert/弹窗未验收 |
| **N-27** | A-04 / M-07 | P1 | **部分修复** | verify-altman A04 + verify-musk M-07 + verify-altman-v2 V-NEW-01；已修：6 个能力页空态「去连接」CTA、token 获取步骤、build15 补齐 10 个缺失 key（`servers.tokenHelpSteps` 等 IPA UI 908 keys 命中、tools tests 35）；缺：默认 Gateway 仍 Nexus 服务 URL（`ChatView.swift:32`→`HermesConnectionSheet.swift:130`）、无 Nexus 登录换 Hermes session/PKCE、token 仍需手动获取；真机连接未验收 |
| **N-28** | M-08 | P1 | **已验证** | verify-musk M-08；`AppModel+Chat.swift:232-234,332`、`AppModel+Providers.swift:159-161,242`（send/sendProvider 返回 Bool，仅完成且无错误 true）；`ChatView.swift:440-442,758-760,857-863`、`DSHViews.swift:222-223` 仅成功后清附件；build15 success；真机弱网/失败路径未验收 |
| **N-29** | M-09 | P1 | **部分修复** | verify-musk M-09 + verify-altman-v2 剩余 P1；`HermesWorkspaceModel.swift:1036,1051-1063`（rewind+send 保存原消息、失败重发原消息、错误区分 restored/lost）；缺：仍非服务端原子 edit/resend 事务，不能保证完整分支恢复（N-29 为跨服务端遗留）；真机弱网未验收 |
| **N-30** | M-10 | P1 | **已验证** | verify-musk M-10；`HermesConversationView.swift:47-60,198-211`（会话错误改「刷新」重载；speech 用 lastText 真重播；assistant 失败发继续请求）、`HermesAudioSupport.swift:146,155`（lastText）、`HermesComposerView.swift:63-65`（语音错误无假重试）、`HermesMessageViews.swift:135`、`HermesTheme.swift:133-160`（retryTitle）；build15 success；真机音频/弱网未验收 |
| **N-31** | M-06 | P1 | **已验证** | verify-musk M-06；`HermesSettingsView.swift:115-125` 已移除记忆假入口（无 memory 行，grep memory-hidden）；build15 success；真机设置页未验收 |
| **N-32** | A-12 | P1 | **已验证** | verify-altman A12；`HermesWorkspaceModel.swift:62-65`（shared 单例）、`ChatView.swift:56-58`（跨 Tab/引擎/深链共享草稿）；build15 success；verify-altman-v2 §5 记“重启不持久化草稿”为 P2 残留（原问题为切 Tab/引擎丢草稿）；真机未验收 |
| **N-33** | M-11 | P2 | **已验证** | verify-musk M-11；`SharedViews.swift:634-636`（上传成功后 `await load()` 刷新目录）；build15 success；真机上传未验收 |
| **N-34** | M-12 | P2 | **部分修复** | verify-musk M-12；`HermesWorkspaceModel.isCreatingSession`、`HermesSessionsView` 头部/空态 busy/disabled；缺：DSH 添加实例、Codex 新建、ModelChat 新建、旧 Hermes 新建未全部加 busy/disabled；真机未验收 |
| **N-35** | M-13 | P2 | **部分修复** | verify-musk M-13；`DSHConsoleView.swift:732-734,758-760`（canSave 禁用）、错误 ErrorBanner；缺：错误仍位于表单底部 caption 红字、未自动滚动/聚焦、无字段级校验提示；FIX-REPORT 曾写已修，按 verify-musk 裁决部分修复 |
| **N-36** | M-14 | P2 | **部分修复** | verify-musk M-14；DSH 顶栏菜单移除重复横屏项；缺：管理双入口仍在、`DSHConsoleView.swift:327` 400ms sleep、重命名静默校验未改；真机未验收 |
| **N-37** | M-15 | P2 | **部分修复** | verify-musk M-15；`HermesNotificationCenter.swift:408-417`（全部清除二次确认）；缺：无 session 通知行仍可点但无反应（:223,230）、单条清除无确认/撤销（:242-246）、全部清除无撤销；真机未验收 |
| **N-38** | M-16 | P2 | **部分修复** | verify-altman-v2 M-16；`HermesMessageViews.swift:387`（按钮改「再次发送」）、`:432`（tool.retry.hint 说明会发新消息）；缺：仍是发送新消息而非确定性工具重试，hint 仅展开详情可见、未加确认；旧 verify-musk 判未修，build15 后按当前代码/verify-altman-v2 裁决部分修复 |
| **N-39** | M-17 | P2 | **部分修复** | verify-altman-v2 M-17；`HermesComposerView.swift:16,103,182-190`（重定向确认 alert）；缺：空草稿/未连接仍 `.disabled` 且无可见原因/hint（:113）；旧 verify-musk 判未修，build15 后裁决部分修复；真机未验收 |
| **N-40** | M-18 | P2 | **部分修复** | verify-altman-v2 M-18；`HermesDiagnosticsView.swift:9,49-70`（busy/ProgressView/disabled/防连点，refresh/reconnect 走 busy）；缺：按钮仍 icon-only 无可见文字/最近结果/失败原因；旧 verify-musk 判未修，build15 后裁决部分修复；真机未验收 |
| **N-41** | M-19 | P2 | **部分修复** | verify-musk M-19；能力页未连接空态已加「去连接」CTA；缺：会话管理 pin/模型按钮、HermesSessionsView 新建 disabled、DSHServer 模型按钮等禁用理由/accessibilityHint 未全补；真机未验收 |
| **N-42** | M-20 | P2 | **已验证** | verify-altman-v2 M-20；`SharedViews.swift:432,451-457`（trimmedPathInput 空 guard、前往 disabled、help「请输入路径」）；旧 verify-musk 判未修，build15 已修，按当前代码裁决已验证；真机 help 不遮挡未验收 |
| **N-43** | M-23 | P2 | **已验证** | verify-musk M-23；`HermesServersView.swift:46-70,103-104`（actionBusy/ProgressView/disabled、断开/清除确认）；build15 success；真机需重点确认同视图 3 个 .alert（:103/:113/:123）均能弹出（verify-musk 新风险）；真机未验收 |
| **N-44** | A-08 | P1 | **部分修复** | verify-altman A08 + verify-altman-v2 剩余 P2；DSH 首屏/空态已人话化（DSHHubView/DSHConsoleView 3 步配对说明、帮助/诊断保留技术细节）；缺：DSH Hub 副标题与添加页 footer 仍有“内嵌桌面前端控制台 / 系统 WebKit / Keychain”等词、部分引导文案未统一；真机未验收 |
| **N-45** | A-11 | P1 | **已验证** | verify-altman A11；`AppModel.swift:24,213-244`（bootstrapOffline）、`OfflineBootView`（网络不可用+重试、保留 cookie）；build15 success；verify-altman-v2 §5 记 bootstrap 对所有错误（含 5xx/401）都走 offline 文案为错误分类 P2 残留；真机飞行模式/502 未验收 |
| **N-46** | A-16 | P2 | **部分修复** | verify-altman A16 + verify-altman-v2 剩余 P2；部分 UI 错误已人话化/ErrorBanner；缺：API 仍透传服务端 detail/error、DSH 部分错误仍含 HTTP 409/429/500 或 localizedDescription，未建立完整错误码→人话映射/原始 detail 折叠；真机未验收 |
| **N-47** | A-15 | P2 | **部分修复** | verify-altman A15 + verify-altman-v2 V-NEW-01/V-NEW-03；DSH 控制台/扫码/文件面板/实例状态已迁 CoreL10n；build15 补 Hermes 10 个缺失 key、检查器 module-aware key 完整性/三元字面量检测（tools tests 35）、IPA 实测 Core 848 + UI 908 = 1756 keys、新增 10 key 全部命中、DSH 步骤 key 真实换行；缺：`DSHWebSession`/`DSHPairing`/`DSHPreflight`/`DSHBridgeSupport` 内部错误串未全迁、检查器 raw literal candidate 未来误判风险；真机未验收 |
| **N-48** | M-22 | P2 | **部分修复** | verify-musk M-22 + verify-altman-v2 剩余 P2；DSH Add/Edit/Instance/List/QR 等 UI 已迁 CoreL10n、高优先按钮文案已补；缺：“取消/关闭/完成/删除/清除/断开”规范未逐页统一、部分旧按钮文案/关闭方式/hardcoded 残留；真机未验收 |

## 3. 对账裁决与矛盾记录（摘要）

- **A13/N-08**：verify-altman 在 build14（d9a5469）判未修，FIX-REPORT 曾写已修不实；build15 `5917534` 实际补 `DevicesView.swift:22-78`，`9e155bc` 编译通过，run `51729808772`/IPA 验证 → 改判 **已验证**。
- **FIX-REPORT P1 22 已修/2 部分** → 本表 P1 **15 已验证 / 7 部分 / 2 待真机 / 0 未通过**：N-06(A10 缺主题)、N-13(A14 Hermes header/DSH 顶栏)、N-17(J-06 Palette shim/间距)、N-44(A08 残余技术词) 按 verify 报告由“已修”改判部分；N-14/N-16 按 verify-jobs 判待真机；N-09 按 verify-altman 判部分；N-27/N-29 仍部分。
- **FIX-REPORT P2 9 已修/7 部分/8 遗留** → 本表 P2 **7 已验证 / 15 部分 / 2 待真机 / 0 未通过**：M-16/17/18 由 build15 改部分、M-20 已修（verify-altman-v2 §3）；N-19/N-22 按 verify-jobs 判待真机；N-20/N-21/N-24、N-34..N-41 等按 verify 报告保留部分；无完全未实施项。
- **verify-altman-v2 “剩余 P1 仅 A04/N-27、N-29、N-09”**：与 MASTER 严重度口径不一致；A08/A10/A14 对应 N-44/N-06/N-13 在原表为 P1，J-06→N-17 也为 P1；按原表严重度保留 P1 部分修复，实现事实一致。
- **M-16/17/18/20**：旧 verify-musk 判未修；build15 实际改码后按 verify-altman-v2 裁决：N-38/39/40 部分修复，N-42 已验证（空路径 guard/disabled/help）。
- **N-35/M-13**：FIX-REPORT 写已修，verify-musk 判部分（错误仍底部红字、不自动滚屏/聚焦）→ 部分修复。
- **V-NEW-01/02/03/05**：build15 IPA 已核对 UI 908/Core 848、新增 10 key 全部命中、DSH 步骤 key 真实换行；文档由 docs commit `6814539` 更新；**V-NEW-04 仍开放**（DSH 会话深链/通知目标只切 Tab 不恢复会话），记入 N-12 部分修复。
- **A05/A11/A12**：维持已验证（静态）；`clearAllStoredCredentials` try?、bootstrap 5xx/401 全走 offline 文案、重启草稿不持久化按 verify-altman-v2 §5 记为 P2 残留，不推翻原问题修复。

## 4. 主要剩余与真机缺口

- P1 部分：N-27（默认 Gateway/OAuth）、N-29（服务端原子编辑重发）、N-09（DSH 移动响应式）、N-06（主题/外观）、N-13（Hermes header/DSH 顶栏统一）、N-17（Palette shim/间距）、N-44（残余技术词）。
- P1 待真机：N-14（composer 材质/滚动/键盘；tint 层级新发现 P2）、N-16（App Switcher 隐私遮罩）。
- P2 主要部分：N-12（V-NEW-04 深链）、N-38/39/40（M-16/17/18 部分）、N-47（DSH 内部错误未迁）、N-46（错误码映射）、N-34/35/36/37/41/48；P2 待真机：N-19（通知横幅）、N-22（回到底部按钮）。
- **真机 0 项已验收**：所有 UI/深浅色/横屏/键盘/滚动/App Switcher/DSH 配对/插件桥/通知/Live Activity/语音/附件/深链仍待按 `DELIVERY.md`/`USER-DECISION-0.8.1.md` 验收。
