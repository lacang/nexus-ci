# 三师复验 · 奥特曼：易用性/融合修复验证

- 复验对象：`lacang/nexus` 分支 `feat/nexus-hermes-dsh-merge` @ **`d9a5469bfc41d018f94f3824f4eae764d0999ff9`**（0.8.1(14)）；工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`（fetch 后 HEAD 一致、`git status --short` 为空）。
- 对照输入：原报告 `altman.md`（A01–A20）、`MASTER-ISSUE-TABLE.md`（N-01–N-48）、`docs/audit/2026-12-25-三师会审/FIX-REPORT.md`、`docs/RELEASE-NOTES-0.8.1.md`。
- 方式：**只读静态复验**（代码/路由/文案/catalog/构建产物）；未改代码、未提交、未推送、未写工作树。
- 构建证据（读取 nexus-ci 产物，非本次重跑）：`nexus-ci` run **51724019299** success；artifact `nexus-0.8.1-unsigned-ipa`（id `17824748502`）；IPA `8,801,789` bytes，SHA-256 `f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`（本地重新 `sha256sum` 一致）；plist `0.8.1 (14)`、`MinimumOSVersion=17.0`；`NexusSelfTest 192/192`；`swift test 179 tests, 7 skipped, 0 failures`（`/opt/data/nexus-release-candidates/0.8.1-hermes-dsh/verification.json`、`artifact/toolchain.txt`、`artifact/plist.txt`）。
- 本地只读检查：`python3 tools/check_localization.py` → exit 0，`1739/1739`，`hardcoded 0`；`python3 -m unittest discover -s tools/tests -p 'test_*.py'` → **33 tests OK**。**但**检查器未校验 Hermes `L10n` key，且发现 16 处缺失（见 §7），所以“hardcoded 0/覆盖率 100%”不等于所有 Hermes 文案可用。
- 真机：**0 项真机/模拟器验证**；所有“已验证（静态）”仍需真机确认视觉/布局/交互/系统权限/后台/配对。

## 0. 核心结论（3 句）

1. **0.8.1 确实修掉了大部分入口/身份/视觉/按钮语义问题**：5 Tab、Hermes 默认直达、DSH 原生/桌面统一、首次引导/帮助、离线启动页、登出清三块凭据、破坏性确认、防连点、颜色/毛玻璃/对比/DSH 基线化均落到代码；G2/G3/G4 静态通过。
2. **但 G1 仍不达标，A13 实际未修**：首次启动含登录+引导+资源+设备分段约 5 步，DSH 配对仍 6+ 步；`DevicesView` 没有 FIX-REPORT 声称的 DSH 实例分区/错误 banner，`dshStore` 未使用、`devicesError` 未渲染。
3. **新发现 0.8.1 回归：16 处 Hermes `L10n` key 缺失（10 个 key）**，导致 token 指引、能力页“去连接”CTA、清除/断开确认、assistant 重试、编辑重发错误直接显示原始 key（如 `servers.tokenHelpSteps`、`servers.connectAction`、`chat.retry.continuePrompt`）；检查器只校验 `CoreL10n`/`NSLocalizedString`，未校验 `L10n`，因此 1739/1739 仍是假绿。**先修 key + A13 + A04 默认 Gateway，再做真机，才可宣称通过。**

## 1. 复验状态统计

- **静态结论**：**已验证（静态）11 / 部分修复 8 / 未修 1 / 纯待真机 0**。
  - 已验证（静态）：A01、A02、A03、A05、A06、A07、A11、A12、A17、A18、A20。
  - 部分修复：A04、A08、A09、A10、A14、A15、A16、A19。
  - 未修：A13。
- **运行态**：**20 项全部待真机/模拟器**（包括静态已验证项；0 项已真机）。CI 构建成功只证明可编译/打包/逻辑测试，不替代真机视觉/交互。
- **新发现**：P1 2 项（V-NEW-01 缺失 Hermes L10n keys；A13 未修/FIX-REPORT 不符可归入未修）、P2 3 项（V-NEW-03 核心 catalog key 转义、V-NEW-04 DSH 会话深链、V-NEW-05 发布文档滞后；另 A04 默认 Gateway 属部分修复）。详见 §7。

## 2. A01–A20 逐条复验

| 原编号 | 原问题 | 状态 | 代码证据 | 复验结论 / 遗留 | 真机 |
|---|---|---|---|---|---|
| **A01** | 首次引导：入口、可跳过/持久化、说明 Dot/Hermes/DSH | **已验证（静态）** | `RootView.swift:6,28-39`；`AppGuideView.swift:69-161`；`@AppStorage("nexus.onboarding.seen.v1")` | 首次登录/解锁后弹 `OnboardingView`；4 张卡说明 Dot/Hermes/DSH/连接帮助；`开始使用`/`跳过` 均写 `onboardingSeen`；持久化 key 正确。真机需确认首次登录后弹窗时机、跳过/完成/手势关闭、小屏滚动。 | 待真机 |
| **A02** | 5 Tab 且 DSH 一级可见 | **已验证（静态）** | `RootView.swift:63-80`（简报/对话/任务/DSH/资源）；`Models.swift:97-118`；`AppGuideView.swift:3-31` | iOS 5 个 Tab，DSH 第 4 项直接可见；工程+设备收进「资源」分段；无 6 Tab/More。macOS 4 Tab（无 DSH）与 `primaryTabs` 一致。真机确认 5 项排版/点击区域。 | 待真机 |
| **A03** | Hermes 直接入口/默认/快捷 | **已验证（静态）** | `AppModel.swift:167-172`（默认 `.hermes`，旧 dsh/dshmac 迁移）；`ChatView.swift:22-40,111-114`；`DotView.swift:207-215`；`AppModel+Chat.swift:14-21` | 对话 Tab 默认 Hermes；简报底部有「进入 Hermes 对话」按钮；引擎选择器只剩 Hermes/模型/Codex；DSH 引擎映射到 DSH Tab。G2 见 §3。按钮位于简报页面下方，真机确认是否需滚动。 | 待真机 |
| **A04** | Hermes 连接/token 指引/默认 Gateway | **部分修复** | `HermesConnectionSheet.swift:53-58,129-133`；`ChatView.swift:32`；`Localizable.xcstrings` 无 `servers.tokenHelpSteps` | token 指引代码已加（`servers.tokenHelp` + `servers.tokenHelpSteps`），但 **`servers.tokenHelpSteps` key 缺失**，UI 显示原始 key（见 §7 V-NEW-01）；**默认 Gateway 仍是 Nexus 服务 URL**（`ChatView:32` → `defaultServerURL` → `HermesConnectionSheet:130`），不是 Hermes Gateway；无 OAuth/PKCE（FIX-REPORT 已承认为遗留）。 | 待真机 |
| **A05** | 登出清 Nexus+Hermes 全部 profile+DSH 配对/Keychain/网站数据；设置显示三块状态 | **已验证（静态）** | `AppModel.swift:247-262`；`HermesWorkspaceModel.swift:287-326`；`DSHInstanceStore.swift:305-317`；`SettingsView.swift:117-123,136-195`；`RootView.swift:187-226` | 设置/锁屏「清除本机连接并退出」二次确认；`logoutAllLocal` 调 `client.logout` + `clearAllStoredCredentials`（所有 profile+legacy Keychain）+ `resetLocalState` + `DSHInstanceStore.clearAll`（实例/Keychain/WebsiteDataStore/pool）+ 清 Nexus；设置显示 Nexus/Hermes/DSH 三块状态。静态通过；**遗留**：`clearAllStoredCredentials` 仍 `try?` 吞 Keychain 错误；DSH `remove` 异步，真机确认网站数据清空。 | 待真机 |
| **A06** | DSH 原生/桌面入口统一，不再只是跳对话 | **已验证（静态）** | `DSHHubView.swift:24-60,94-104`；`ChatView.swift:34-36,111-114`；`AppModel+Chat.swift:14-21` | DSH Tab 内直接 `NavigationLink` 到 `DSHServerView`/`DSHMacView`；远程桌面卡/实例打开控制台；对话引擎不再列 DSH；`selectEngine(.dsh)` 会切 DSH Tab。DSH Hub 接全局工具栏。 | 待真机 |
| **A07** | iOS 最低 17.0 与文档一致 | **已验证（静态）** | `ios/project.yml:5`；`RELEASE-NOTES-0.8.1.md:6,55`；`NEXUS-MERGE-REPORT.md` §7；`DSHHubView.swift:73-77` | project.yml `iOS 17.0`；0.8.1 发布说明明确提升；DSH Tab 不再按 16/17 隐藏（`DSHConsolePresenter` 仍保留 `#available` 但最低已是 17，无害）。**文档残留**：0.8.0 历史章节仍写 16.0（历史说明可接受，建议加“0.8.1 起 17”注）。 | 待真机 |
| **A08** | DSH 人话化（黑话清理/收进帮助） | **部分修复** | `DSHHubView.swift:18,51-57`；`DSHConsoleView.swift:243-259,703`；`AppGuideView.swift:184` | 首屏/空态已从 `WKWebView/stock/frontend/43 位/dsh1/dsh2` 改成人话（远程桌面工作台/配对码/自建证书）；**残留**：DSH Hub 副标题仍“原生 DSH 能力与内嵌桌面前端控制台”，添加页 footer 仍有“系统 WebKit/Keychain”，帮助术语仍有“WebView”。属 P2 文案打磨，不影响主路径。 | 待真机 |
| **A09** | DSH 竖屏/小屏可读性（横屏提示/缩放/focus） | **部分修复** | `DSHConsoleView.swift:289-323`（竖屏提示+旋转按钮）；`DSHWebSession.swift:191-209`（viewport 1280 + min-scale 0.2/max 5/user-scalable） | 有真实措施：竖屏时顶部显示「横屏阅读更完整」+「旋转」；WebView 允许 0.2–5 倍缩放/双指缩放；帮助页给“横屏/双指缩放”提示。**核心未变**：仍强制 1280px 桌面布局，未接 DSH 移动响应式；SE/Pro Max 可读性待真机。 | 待真机 |
| **A10** | 设置含 DSH 配对/通知/主题/帮助 | **部分修复** | `SettingsView.swift:92-123,160-182`；`NexusHelpView`；`SettingsView.swift:22-55` | 已含 Hermes 设置、DSH 实例与配对、通知与权限、帮助与关于、三块连接状态；**无主题/外观设置**（全仓源码无主题偏好，仅系统深浅色）；DSH 控制台仍自定义顶栏（必要）但设置入口已补。 | 待真机 |
| **A11** | 离线启动保留会话+网络状态+重试 | **已验证（静态）** | `AppModel.swift:24,213-244`；`RootView.swift:14-18`；`AppGuideView.swift:34-67` | 有 cookie 且网络失败 → `bootstrapOffline=true` 保留 cookie → `OfflineBootView` 显示“网络暂时不可用/已保留本机登录凭据/重试连接”；`retryBootstrap` 重试；不会直接回登录页。**遗留**：`catch` 对所有错误（含 5xx/401）都走 offline 文案，错误分类仍粗；真机飞行模式/服务 502 验证。 | 待真机 |
| **A12** | Hermes 草稿切 Tab/引擎不丢（model 生命周期） | **已验证（静态，切 Tab/引擎）** | `HermesWorkspaceModel.swift:57-58`；`HermesWorkspaceView.swift:27-28`；`ChatView.swift:32`；`HermesRootView` 共享 | `HermesWorkspaceModel.shared` 跨 Chat/DSH/深链 sheet 共享；切 Tab/引擎不再销毁 `@StateObject`，草稿/会话状态保留。**遗留**：App 重启仍不持久化草稿（原任务只要求切 Tab/引擎）；真机切 Tab/引擎/后台验证。 | 待真机 |
| **A13** | 设备页纳入 DSH 实例/刷新错误重试 | **未修** | `DevicesView.swift:19-65`（无 DSH 分区；`:22` `dshStore` 未使用）；`AppModel.swift:49,432-441`（设置 `devicesError`）；`DevicesView` 无 `devicesError`/顶部 `ErrorBanner` | **FIX-REPORT N-08 声称“DevicesView:22-77 DSH 实例分区/错误 banner”，但 d9a5469 代码没有**：`DevicesView` 只有云服务器/Mac/Zero/MiTV/C152/P4X 旧列表；`dshStore` 是未使用属性；`devicesError` 从未渲染；`refreshDevicesLegacy` 只写字段。DSH 实例仍只能在 DSH Tab/Settings 看到；`/api/devices` 失败用户看不到错误。**G1 因此仍不达标**。 | 待真机 |
| **A14** | 页面外壳/工具栏一致性 | **部分修复** | `HermesSettingsView.swift:141-143`；`HermesNotificationCenter.swift:392-394`；`HermesServersView.swift:86-88`；`HermesSessionManagementView.swift:97-99`；`DSHConsoleView.swift:722-724,954-956`；`DSHLegacyStyle.swift:33-48`；`DSHHubView.swift:94-95` | Hermes/DSH 列表统一 plain+隐藏底+背景；DSH Form 改 List；去渐变；DSH Hub 接全局铃铛/齿轮；DSH 控制台仍自定义顶栏（必要）；**Hermes 工作区仍自定义 header**（服务器 chip/铃铛/新建/ellipsis），与全局工具栏不完全统一；A14 部分修复。 | 待真机 |
| **A15** | DSH 本地化/检查器盲区 | **部分修复** | `tools/check_localization.py:608,652-665`（DSH strict）；`DSHConsoleView`/`DSHQRScanner`/`DSHFilePanel` 已用 `CoreL10n`；`DSHWebSession.swift:61-98`、`DSHPairing.swift:191-205`、`DSHPreflight.swift:29-39`、`DSHBridgeSupport` 仍中文直出；catalog 缺 Hermes L10n keys | DSH UI 目录严格检查已加、控制台/扫码/文件面板/实例状态迁移；**残留**：DSH 内部错误/pairing/preflight/bridge 文案未入 catalog；检查器仍不校验 `L10n`（Hermes UI），发现 16 处缺失（V-NEW-01）；DSH 配对步骤 key 存在转义错误（V-NEW-03）。 | 待真机 |
| **A16** | 错误文案人话化 | **部分修复** | `APIClient.swift:18-21,107-116`（仍透传 detail/error）；`DSHWebSession.swift:65-98`、`DSHPreflight.swift:29-39`；`DSHConsoleView.swift:716-719`（添加页 `saveError` 仍 caption 红字） | DSH 空态/加载失败/扫码错误已改人话+ErrorBanner；但 API 仍透传服务端 `detail`/`error`、HTTP 码；DSH 内部错误仍有 `localizedDescription`/HTTP 码；添加页 `saveError` 未用 ErrorBanner。部分修复。 | 待真机 |
| **A17** | 无实例直接添加 | **已验证（静态）** | `DSHHubView.swift:58-60,96-104` | 无实例时点 `DSHHomeCard` 直接 `showAdd=true` 打开 `DSHAddInstanceView` sheet；保存后 setActive+consolePresented；有实例才进控制台。 | 待真机 |
| **A18** | Tab 持久化 | **已验证（静态）** | `AppModel.swift:27-32,173-182` | `selectedTab`/`resourceSection` didSet 写 UserDefaults，init 恢复；旧 `.projects/.devices` 映射到 `.resources`；首次默认简报/工程。 | 待真机 |
| **A19** | 深链一致/preflight | **部分修复** | `DSHInstanceStore.swift:374-392`（pair 先 `DSHPreflight.verify`）；`HermesRootView` `:7-23` 关闭按钮；`NexusApp.swift:13-16` 移除 DSH 重复处理；`NexusApp.swift:17-22` 仍 sheet 打开 Hermes | DSH pair 深链 preflight + 失败打开管理；HermesRootView 加关闭；RootView/NexusApp 不再重复消费 DSH；**遗留**：Hermes 深链仍以 sheet 打开而非切到对话 Tab（FIX-REPORT 承认为部分）；DSH 会话深链/通知目标只切 DSH Tab，不恢复具体会话（V-NEW-04）。 | 待真机 |
| **A20** | 帮助/术语页 | **已验证（静态）** | `AppGuideView.swift:164-220`；`SettingsView.swift:110-114,180-182` | `NexusHelpView` 含三块定位、连接方式（含 Hermes 令牌/DSH 配对）、术语对照、常见错误（离线/证书/配对码过期/桌面太小）、版本；设置可直达；帮助中仍保留 WebView 等术语，但已作为解释性内容。 | 待真机 |

## 3. 重新走查 G1–G5（静态）

| 任务 | 新路径/步数 | 判定 | 证据 |
|---|---|---|---|
| **G1** 首次启动→连接/配对→看到设备在线（≤3 步） | 首次：登录页输入口令+登录（2）→ 首次引导“开始使用”（1）→ 简报 → 资源 Tab（1）→ 设备分段（1）→ 设备列表 = **5 步**（若引导已看/跳过且上次资源分段为设备可降到 3–4）。DSH 配对：登录+引导 + DSH Tab + 添加/扫码/保存 = **6+ 步**。设备页不显示 DSH 实例（A13 未修）。 | **不通过**（首次 5 步；DSH 6+；设备页无 DSH 实例） | `RootView.swift:14-23,28-39,63-80`；`AppGuideView.swift:69-161`；`AppModel.swift:30-32,173-182`；`DevicesView.swift:19-65`（无 DSH 分区）；`DSHHubView.swift:58-60,96-104` |
| **G2** 首页→Hermes 对话发消息收回复（≤2 步进会话） | 默认简报页：点底部「进入 Hermes 对话」**1 步**进入 Hermes；对话 Tab 默认 Hermes **0 步**；发送另需输入+点发送 2 步（从简报全流程 3 步）。按钮位于简报页面下方，可能需滚动。 | **通过（静态，进会话≤2 步）**；全流程从简报为 3 步 | `DotView.swift:192-215`；`ChatView.swift:22-40`；`AppModel.swift:167-172` |
| **G3** DSH 板块发起会话/查看任务并回来 | DSH Tab → 本机 DSH（1）→ “+”新建（2）→ 创建会话（3）→ 返回 DSH Hub（4）；或 DSH Tab → Mac 工作台（1）→ 任务列表（默认）→ 点任务（2）→ 关闭（3）→ 返回（4）；远程桌面：DSH Tab → 卡片/实例（1）→ 全屏控制台，关闭返回（2），需配对。 | **通过（静态；原生 4 步，远程 2 步+配对；不再跳对话 Tab）**；远程 WebView 会话待真机 | `DSHHubView.swift:24-60`；`DSHViews.swift:34-51,642-667`；`DSHConsoleView.swift:43-110` |
| **G4** 首页→设置改偏好并持久化 | 简报右上角齿轮（1）→ 设置；Face ID 开关（2）→ `setBiometric` 写 UserDefaults 并立即生效；另有 DSH 实例/配对、通知、帮助；**无主题设置**。 | **通过（静态；Face ID 等偏好；主题缺口）** | `RootView.swift:254-259`；`SettingsView.swift:65-70,92-123`；`AppModel.swift:668-672`（`setBiometric`） |
| **G5** 断网/未登录/未配对：清楚状态+下一步 | 离线有 cookie → `OfflineBootView`“网络暂时不可用/保留凭据/重试连接”；未登录 → 登录页；DSH 未配对 → 人话 3 步空态 + 添加；**Hermes 未连接/能力页**：有“去连接”CTA 但 `servers.connectAction` key 缺失，按钮显示原始 key；连接页 token 指引 `servers.tokenHelpSteps` key 缺失显示原始 key；默认 Gateway 仍 Nexus URL。 | **部分通过**（离线/DSH 已改善；Hermes 连接/能力页存在原始 key 回归） | `AppModel.swift:213-244`；`RootView.swift:14-18`；`AppGuideView.swift:34-67`；`DSHConsoleView.swift:243-279`；`HermesConnectionSheet.swift:53-58,129-133`；`HermesAutomationsView.swift:16-23`；`Localizable.xcstrings` 缺失 key（§7） |

## 4. 融合度 7 项（复验）

| 项 | 结论 | 证据/说明 |
|---|---|---|
| 1. 入口架构 | **通过（静态，有残留）** | 5 Tab：简报/对话/任务/DSH/资源；DSH 一级可见；DSH 原生/桌面统一在 DSH Tab；Hermes 默认直达；Dot 只读；DSH 从对话引擎移除。残留：DSH Hub 副标题仍技术化；DSH 控制台自定义顶栏；`DSHHomeCard` 仍用 `desktopcomputer` 图标（Mac 原生已用 laptopcomputer，可区分）。 |
| 2. 身份与数据 | **部分** | 登出清三块凭据 + 设置三块状态（A05 已修）；但 Hermes 仍需手动 token/无 OAuth（A04），DSH 独立配对，模型配置/会话仍各自独立；A13 设备页不显示 DSH 实例。 |
| 3. 一致性 | **部分** | 列表样式/背景/DSH Hub 工具栏/色板/三级文字/毛玻璃已统一；Hermes 自定义 header、DSH 控制台自定义顶栏仍在；无主题设置；Hermes UI 缺失 L10n keys 导致原始 key 露出。 |
| 4. 切换成本 | **通过（静态）** | 5 Tab；DSH 原生在 DSH Tab 内直接 NavigationLink；Hermes 共享 model 草稿；DSH web session pool 保留 3 个 warm；G2/G3 步数改善；G1 首次仍 5 步。 |
| 5. 原 App 是否被架空 | **通过（静态）** | 资源 Tab 保留工程+设备；原 Hermes 回退开关保留；DSH 原生 Server/Mac 保留；设置/运维入口保留。旧 DSH 实例数据迁移未验证（新 store 命名空间）。 |
| 6. 首次使用 | **通过（静态，有 G1 缺口）** | 首次登录后 Onboarding（4 卡，可跳过/持久化）+ 帮助/术语页；但引导本身增加 1 步，G1 仍 >3；引导在登录后而非登录前。 |
| 7. 错误与空态 | **部分** | 离线页、DSH 人话空态、确认弹窗、错误 banner 改善；但 16 处 Hermes L10n key 缺失显示原始 key；DSH 内部错误/API detail 仍技术化；A13 设备错误不显示。 |

## 5. Nielsen 十条（复验）

| # | 原则 | 判定 | 证据/说明 |
|---|---|---|---|
| 1 | 可见状态反馈 | **Pass\*** | 离线页/重试、状态胶囊、连接状态、DSH 加载/遮罩；例外：Hermes 缺失 key 显示原始 key（V-NEW-01）。 |
| 2 | 符合真实世界语言 | **Pass\*** | DSH 首屏/空态已改人话；残留 DSH Hub 副标题/添加页 WebKit/Keychain、帮助 WebView。 |
| 3 | 用户可控可撤销 | **Pass\*** | 登出/清除连接/断开/清通知全部确认；单条通知清除撤销仍未做（N-37 部分）；`clearAllStoredCredentials` 仍 `try?`。 |
| 4 | 一致性与标准 | **Pass\*** | 列表/背景/色板/毛玻璃/DSH 基线化；Hermes 自定义 header/DSH 自定义顶栏仍在；无主题。 |
| 5 | 防错 | **Pass** | 破坏性操作确认、DSH `canSave` 禁用、pair 深链 preflight、HTTPS 校验；默认 Gateway 仍需用户手改。 |
| 6 | 识别而非记忆 | **Pass** | 5 Tab、Hermes 默认、DSH 统一入口、Onboarding/Help；A13 设备页仍找不到 DSH 实例。 |
| 7 | 灵活高效 | **Pass\*** | G2/G3/G4 改善；G1 首次 5 步、DSH 配对 6+ 步；A09 仍 1280 桌面。 |
| 8 | 美观简洁 | **Fail（待真机）** | 无截图/真机；静态上 DSH 桌面仍 1280px，SE/Pro Max 可读性未验证；DSH 控制台仍自定义顶栏。 |
| 9 | 错误恢复 | **Fail** | 离线/DSH 错误恢复改善；但 V-NEW-01 原始 key、DSH/API 错误详情仍技术化、A13 设备错误无 UI。 |
| 10 | 帮助与文档 | **Pass** | Onboarding + Help/术语/常见错误；建议补“Hermes 令牌从哪来”的逐步截图/链接。 |

## 6. 新发现问题（回归/遗留）

### V-NEW-01（P1，回归）Hermes UI 缺失 16 处 L10n key（10 个 key），直接显示原始 key

- 事实：`L10n.string` 在 Hermes UI 使用 10 个 catalog 不存在的 key；`NSLocalizedString` 缺 key 会返回 key 本身，用户看到 `servers.tokenHelpSteps` 等原文；构建的 0.8.1 IPA 内 `NexusHermesKit_NexusHermesKitUI.bundle/.../Localizable.strings` 也确认这些 key 不存在（896 keys）。
- 影响位置/证据：
  - `servers.tokenHelpSteps`：`HermesConnectionSheet.swift:56`（token 指引关键新增行）。
  - `servers.connectAction`：`HermesAutomationsView.swift:23`、`HermesMCPView.swift:22`、`HermesSkillsView.swift:32`、`HermesPluginsView.swift:21`、`HermesConfigEnvView.swift:21`、`HermesModelSettingsView.swift:37`（六个能力页的“去连接”按钮）。
  - `servers.forget.confirm` / `servers.forget.confirmMessage`：`HermesConnectionSheet.swift:112,124`；`HermesServersView.swift:113`；`servers.disconnect.confirm`：`HermesServersView.swift:103`（清除/断开确认弹窗）。
  - `notifications.clearAll.confirm` / `notifications.clearAll.confirmMessage`：`HermesNotificationCenter.swift:413,417`（清全部通知确认）。
  - `chat.retry.continuePrompt`：`HermesConversationView.swift:207`（assistant 失败“重试”会把这串 key 作为用户消息发送）。
  - `chat.editResend.restoredOriginal` / `chat.editResend.originalLost`：`HermesWorkspaceModel.swift:1059`（编辑重发失败提示）。
- 根因：`tools/check_localization.py:50` 的 `localized` 只识别 `CoreL10n.string/format`、`NSLocalizedString`、`String(localized:)` 等，不识别 Hermes 的 `L10n.string/format`，所以 16 处缺失仍报 `1739/1739, hardcoded 0`。
- 改法：在 Hermes UI catalog 补这 10 个 key（中文值需与现有语气一致）；`check_localization.py` 增加 `L10n\.(?:string|format)` 校验（按 UI catalog）；补测试；重新构建/真机检查这些路径。
- 影响 A04/A05/A16/A19/G5；修复前不能称 0.8.1 文案可用。

### V-NEW-02（P1，A13 未修/FIX-REPORT 不符）

- `FIX-REPORT` N-08 声称 `DevicesView.swift:22-77` 已有 DSH 实例分区/错误 banner；但 d9a5469 `DevicesView.swift:19-65` 没有 DSH section，`:22` 的 `dshStore` 未使用；`AppModel.swift:49,432-441` 写了 `devicesError`，`DevicesView` 无任何 `devicesError`/顶部 `ErrorBanner`。实际仍是旧 6 设备列表。需补 DSH 分区 + 错误 banner + 重试，并更新 FIX-REPORT/MASTER 状态（当前仍“已修待复验”）。

### V-NEW-03（P2）DSH 配对步骤 key 转义错误

- `DSHConsoleView.swift:259` 使用 `CoreL10n.string("1. ...\n2. ...")`（运行时换行）；Core catalog 对应 key 的 JSON 字符串为字面 `\\n`（反斜杠+n，`key chars [92,110]`），运行时 key 不匹配，回退到中文原文；当前中文可见，但未来 en 不会命中。`check_localization` 用 raw literal 候选误匹配该 key。
- 改法：修正 catalog key 为真实换行；检查器对 `CoreL10n` 只以解码后 runtime key 匹配，不把 raw literal 当候选；补测试。

### V-NEW-04（P2）DSH 会话深链/通知目标不恢复具体会话

- `AppModel+Chat.swift:14-21` 把 `.dsh/.dshmac` 直接改为 `selectedTab=.dsh` + `selectedEngine=.hermes` 并 return；`AppModel.swift:537-553` 对 agent dsh/dsh-mac 也 `selectedTab=.dsh` 后直接 return，没有调用 DSH 原生会话/任务选择。`nexus://chat?agent=dsh` 或 DSH 会话通知目标只会切到 DSH Tab，不能打开具体会话。原 A19 深链一致性尚未覆盖此项。
- 改法：DSH 深链/目标路由到 DSHHub 后按 session/task id 进入对应原生视图；或明确只打开 DSH Hub 并在文档说明。

### V-NEW-05（P2）发布文档滞后

- `docs/RELEASE-NOTES-0.8.1.md:7,60` 仍写“GitHub Actions 计费阻断、未编译/未截图/未真机”；`FIX-REPORT` 也写“未验证/构建阻塞”；但 nexus-ci run 51724019299 已成功构建 IPA、NexusSelfTest 192/192、179/7 skipped（`verification.json`/`toolchain.txt`）。应更新为“nexus-ci 构建成功，Actions 计费仍阻断，真机未验”，避免评审误判。

### 其他残留（不单独编号）

- A04：默认 Gateway 仍为 Nexus URL（`ChatView.swift:32` → `HermesConnectionSheet.swift:130`）；token 指引缺 key（V-NEW-01）；未做 OAuth/PKCE（已声明限制）。
- A08/A14/A15/A16/A19：DSH Hub 副标题/添加页仍技术词；Hermes 自定义 header/DSH 控制台自定义顶栏；DSH 内部错误/API 错误仍原始 detail/HTTP 码；Hermes 深链仍 sheet。
- A10：无主题/外观设置（仅系统深浅色）。
- A05：`clearAllStoredCredentials` 仍 `try?` 吞 Keychain 错误；DSH `remove` 异步，真机确认清空。
- A11：`bootstrap` 对所有错误（含 5xx）都走 offline 文案，建议区分服务不可用/网络离线。
- A12：切 Tab/引擎共享已修，App 重启草稿仍不持久化。
- A13：见 V-NEW-02。

## 7. 证据与验证限制

- 工作树：`d9a5469bfc41d018f94f3824f4eae764d0999ff9`，`git status --short` 空；未改任何文件。
- 构建/CI（读取已有产物，未重跑）：`/opt/data/nexus-release-candidates/0.8.1-hermes-dsh/verification.json`（run 51724019299 success、IPA SHA、plist 0.8.1(14)/iOS17、widget）、`artifact/toolchain.txt`（NexusSelfTest 192/192；Swift 179/7 skipped/0 failures）、`artifact/plist.txt`；本地 `sha256sum` IPA 一致。
- 本地静态：`check_localization.py` exit 0（1739/1739、hardcoded 0）但缺 Hermes L10n key 校验；`tools/tests` 33 tests OK。
- **未执行**：真机/模拟器、浅/深色截图、横屏/SE/Pro Max、键盘/滚动穿栏、App Switcher、DSH 配对 POST/多实例隔离/WebView 1280 实际可读性、Live Activity/通知/插件桥。所有“已验证（静态）”仍需真机复核；未复验不得写“已验证”最终态。
- 本报告只写 `/opt/data/nexus-audit-reports/verify-altman.md`，未改工作树/未提交/未推送/未输出凭据。

## 8. 复验清单打勾

- [x] 阅读 `00-总则.md`、`03-奥特曼-易用性与融合.md`、原 `altman.md`、`MASTER-ISSUE-TABLE.md`、`FIX-REPORT.md`、0.8.1 发布说明。
- [x] fetch 确认 `feat/nexus-hermes-dsh-merge` HEAD `d9a5469`、工作树干净。
- [x] A01–A20 逐条静态复验（状态/证据/遗留）。
- [x] G1–G5 重新走查（新步数/判定）。
- [x] 融合度 7 项、Nielsen 10 条。
- [x] 核心结论 3 句、遗留/新发现。
- [x] 构建产物/IPA SHA/CI 证据核对（nexus-ci run 51724019299）。
- [ ] 真机/模拟器验证（未执行；0 项真机）。
