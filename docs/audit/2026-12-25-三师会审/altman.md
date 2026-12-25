# 三师会审 · 奥特曼：易用性与三端融合审计

- 审计对象：`lacang/nexus` 分支 `feat/nexus-hermes-dsh-merge`，工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`，HEAD `3c9ae175135885d0c9bfc12cc689d089599c33b8`（`3c9ae17`）。
- 范围：全 App 首次使用、首页/导航/设置/会话/设备、Hermes 板块、DSH 板块（原生 + 桌面控制台）、原 App 融合。
- 方式：**只读静态走查**（代码/路由/文案/本地化检查输出）。**未构建、未运行模拟器、未真机、无截图/录屏**：Actions 因计费在 guard 阶段失败（`docs/RELEASE-NOTES-0.8.0.md:43`、`docs/merge/NEXUS-MERGE-REPORT.md:46-55`），不能声称 macOS 编译/打包或真机通过。下文所有步数均为按代码路径还原，不代表真机实测。
- 只读确认：未修改/提交/推送任何代码；报告仅写入 `/opt/data/nexus-audit-reports/altman.md`。

## 0. 核心判断（4 句）

1. **能力已经合并，但用户看到的是 6 个入口、三套连接和三套设置，而不是一个 Nexus**；当前最大的债是入口架构与身份/设置的融合，不是功能数量。
2. 首次使用没有统一欢迎/引导：默认落在 `Dot`，Hermes 藏在“对话→引擎选择”且首次要另配 Gateway 令牌，DSH 要 6 步以上配对、在 iOS 16 直接没有入口；**G1/G2/G5 不达标**。
3. 原生 DSH 会话/任务能走通，但 DSH 板块本身只是跳板，点卡片会跳到“对话”Tab；设备页又不显示 DSH 实例，用户必须记住“东西在哪”。
4. 好的基础是：颜色 token 已对齐、多数空态/错误有重试、DSH 配对页有分步说明；应**先统一入口/设置/身份，再处理 DSH 黑话与 1280px 桌面缩放，最后真机验证**，此前不宜称“融合完成”。

## 1. 5 条关键任务走查（G1–G5）

> 步数按用户动作计（输入/点击各算 1 步）；无真机，均为静态路径。默认首页 = 启动后落在 `Dot`（`AppModel.swift:25`）。

| 任务 | 起点 → 每一步 | 步数 | 是否阻塞 | 判定 | 证据 |
|---|---|---|---|---|---|
| **G1** 首次启动 → 配对/连接 → 看到设备在线（≤3 步） | App 路径：首次启动 LoginView（服务器已预填）→ 输入口令 → 点“登录” → 默认落 Dot → 点“设备”Tab → 设备列表；仅当 `/api/devices` 成功且 `legacy(d.id)` 有数据时才显示在线状态胶囊。DSH 路径：登录 → DSH Tab → DSH 桌面版卡片 → 空控制台“添加 DSH 实例” → 扫码/粘贴/手动 → 保存/预检 → 控制台。 | App 路径约 **3 步**（输入、登录、设备）；DSH 配对 **6+ 步** | App 登录不阻塞；**DSH 配对无 ≤3 步路径；设备页不显示 DSH 实例**；iOS 16 无 DSH Tab；`/api/devices` 失败时无错误提示、只保留旧数据 | **不通过** | `RootView.swift:100-174`（LoginView）、`:47-69`（6 Tab）、`AppModel.swift:25,194-217`；`DevicesView.swift:10-17,22,28-49`；`AppModel.swift:365-372`（设备失败静默）；`DSHHubView.swift:53-54`；`DSHConsoleView.swift:229-287,266-270`；`DSHConsoleView.swift:599-725`（配对）；`RootView.swift:63-68`（iOS16 隐藏）；`RELEASE-NOTES-0.8.0.md:47` |
| **G2** 首页 → Hermes 对话发消息收回复（≤2 步进会话） | 首页（默认 Dot）→ 点“对话”Tab → 点顶部引擎条 → 在“选择引擎”里点 Hermes → 进入 Hermes 工作区 → 输入并发送。首次还要在“连接设置”粘贴 Hermes 访问令牌（无 OAuth）。Dot 本身可 2 步发消息（输入+发送），但标签是 Dot、走 Nexus 后端，不是 Hermes 板块。 | 进入 Hermes 工作区 **3 步**，发送再 **1–2 步**（≥4 步）；首次配令牌另加 2+ 步 | **阻塞/超步数**：Hermes 不是一级入口；默认引擎是 `provider:deepseek`；无令牌时为空态“连接设置”，且明确“不提供 OAuth 登录”，新用户不知道去哪里拿令牌 | **不通过**（Dot 2 步为旁路，不等于 Hermes 板块） | `AppModel.swift:159-163`（默认引擎）、`:25`（默认 Tab）；`ChatView.swift:22-40,54-70,112-202`；`ChatView.swift:32`（传 Nexus URL 作 Hermes 默认 URL）；`HermesWorkspaceModel.swift:119-139`（独立 ServerStore/Keychain）；`HermesConnectionSheet.swift:22,44-82,107-121`；catalog `servers.tokenHelp`（“本客户端不提供 OAuth 登录”）；`HermesSessionsView.swift:257-273`（空态动作“连接设置”） |
| **G3** 在 DSH 板块发起会话/查看任务并回来 | 原生 DSH Server：DSH Tab → 点“DSH Server（原生）”卡片（跳到对话 Tab 并选引擎）→ 点“+”新建会话 → 填可选标题/工作目录 → 点“创建会话” → 切回 DSH Tab。原生 DSH Mac：DSH Tab → “DSH Mac（原生）” → 对话 Tab 默认“任务”列表 → 点任务看详情 → 关闭 → 切回 DSH Tab。DSH 桌面版：DSH Tab → 卡片/实例 → 控制台；需先配对，Web 内会话/任务未真机验证。 | 原生 **4–5 步**（含切回 DSH Tab） | 原生静态路径无阻塞；**DSH 板块本身不承载原生会话/任务，返回要切 Tab**；DSH 桌面版依赖配对与 WebView，未验证 | **部分通过**（原生可用，但路径绕；桌面版待真机） | `DSHHubView.swift:27-42`；`ChatView.swift:34-38,112-117`；`DSHViews.swift:34-51,133-137,341-388`；`DSHViews.swift:642-667,703-789`（Mac 任务）；`DSHHubView.swift:53-54`；`DSHConsoleView.swift:46-57,569-725` |
| **G4** 首页 → 设置改一项偏好（主题/通知/配对管理）并持久化 | 首页（Dot）→ 右上角齿轮打开 Settings sheet → 开/关“启动时使用 Face ID / 本机密码锁定” → `setBiometric` 立即写 `UserDefaults("nexus.biometric")` 并立即 `locked = true`。 | **2 步**（开设置、拨开关） | **主题/通知/DSH 配对管理不在 Settings**；DSH Tab 没有齿轮/铃铛；DSH 实例管理只在控制台顶部菜单；`DSHSettingsCard` 定义未使用；从 DSH Tab 到设置需先切 Tab | **部分通过**（Face ID 偏好可持久化；示例中的主题/通知/DSH 配对不可达） | `RootView.swift:205-236`（全局工具栏）；`SettingsView.swift:12-102`（只有连接/版本、模型、本机安全、SideStore、退出）；`AppModel.swift:597-600`（持久化/立即锁）；`DSHHubView.swift:10-88`（无 `.nexusGlobalToolbar`）；`DSHConsoleView.swift:1020-1041`（`DSHSettingsCard` 无调用） |
| **G5** 断网/未登录/未配对时任意板块有清楚状态与下一步 | 未登录：LoginView；断网+已有 cookie：`bootstrap()` 请求失败 → `catch` 仅 `authenticated = false`，**不设置 loginError** → 回 LoginView，无“网络不可用/重试”说明；Hermes 未连接：空态“还没有会话/开始一个新会话，或检查服务器连接”+“连接设置”，但需手填 Gateway 地址+令牌；DSH 未配对：空控制台有 3 步配对说明，加载失败有重试/重新配对/管理实例；iOS 16 无 DSH 入口。 | 未登录 1 屏；断网 0 提示；Hermes 令牌无获取路径；DSH 配对说明可见 | **阻塞/误导**：离线启动被当成未登录；Hermes 新用户没有令牌获取下一步；DSH 仅 iOS17+ 且错误详情含 HTTP 码/技术词 | **不通过**（DSH 未配对空态本身较好） | `AppModel.swift:194-217`；`RootView.swift:14-15`；`LoginView` 错误展示 `RootView.swift:146-149`；`HermesSessionsView.swift:257-273`；`HermesConnectionSheet.swift:22,44-82`；`DSHConsoleView.swift:229-287,336-397`；`DSHWebSession.swift:61-98`；`DSHHubView.swift:119-133`；`RELEASE-NOTES-0.8.0.md:47` |

## 2. 融合度 7 项逐项结论

### 2.1 入口架构：**Fail**

**能力清单 vs 入口**

| 能力块 | 实际能力 | 入口 | 备注 |
|---|---|---|---|
| Nexus 原 App | Dot 总管/对话、任务、工程、设备（云服务器/Mac/Zero/MiTV/C152/P4X）、运维消息、设置、模型 API 对话、Codex | 6 个一级 Tab（Dot/对话/任务/工程/设备/DSH，iOS17+）；右上铃铛/齿轮（仅部分 Tab） | 原 5 Tab 保留（`RootView.swift:47-62`）；默认 Dot |
| Hermes | Hermes 工作区：会话/流式/审批/追问/附件/语音/通知/Live Activity/设置/模型/技能/MCP/插件/自动化/配置/记忆；旧 `HermesChatView` 回退开关 | “对话”Tab → 顶部引擎条 → 选择引擎 → Hermes；`nexus-hermes://`/App Intents 以 sheet 打开 `HermesRootView` | **无一级入口**；独立连接/令牌；`ChatView.swift:26-33,54-70,112-202`；`NexusApp.swift:19-24` |
| DSH 原生 | DSH Server：对话/文件/定时/用量；DSH Mac：任务/文件/会话/更多；既有 `DSHViews.swift` 保留 | DSH Tab 的两张原生卡片（跳到“对话”Tab 并切引擎）；“对话”Tab 的引擎选择器也可选 DSH Server/Mac | **同一能力两个入口**；DSH 板块不是原生会话所在 |
| DSH 桌面版 | 完整 DSH 桌面 stock 前端（WKWebView）；配对/多实例/扫码/深链/文件保存/横屏 | DSH Tab → `DSHHomeCard` 或实例列表 → 全屏 `DSHConsoleView` | 配对/管理在控制台内部；App 设置无入口 |
| 全局 | 设置（连接/版本、模型供应商、Face ID、解锁、退出）；运维消息（铃铛） | 仅 Dot/对话/任务/工程/设备有 `.nexusGlobalToolbar`；DSH Tab 无 | `RootView.swift:205-236`；`DSHHubView.swift:10-88` 无工具栏 |

**重复入口 / 只活在壳里 / 命名**

- **重复入口**：DSH Server/Mac 同时在 DSH Hub 卡片（`DSHHubView.swift:27-42`）和“对话→选择引擎”（`ChatView.swift:112-117`）出现；设置同时有 Nexus Settings sheet 与 Hermes 自己的 Settings sheet（`HermesWorkspaceView.swift:57-59`）；“设备”页与 DSH 实例列表是两套设备概念（`DevicesView.swift:10-17` vs `DSHHubView.swift:54-79`）。按 03 技能，重复入口应 P1。
- **只活在壳里**：`DSHSettingsCard` 已实现但全仓无调用（`DSHConsoleView.swift:1020-1041`），DSH 设置/配对没有进入 App 设置；Hermes 设置只在 Hermes 工作区内部；Hermes 深链以 sheet 打开而非切换 Tab（`NexusApp.swift:19-24`，`RELEASE-NOTES-0.8.0.md:54`）。
- **一级导航数量/命名**：6 个 tabItem（`RootView.swift:47-69`）。iPhone 标准 TabBar 直接可见项上限 5，第 6 项（DSH 排最后）高概率折叠到 **More**；这会直接隐藏 DSH 入口（**待真机/模拟器确认具体顺序**）。名称 `Dot`、`DSH` 对首次用户无解释；“对话”里混了模型 API、Hermes、DSH Server、DSH Mac、Codex，用户不知道点哪个。
- **术语对照表**：

| 当前叫法 | 用户实际理解 | 建议人话 | 说明 |
|---|---|---|---|
| Dot | 不知道是什么 | **总管（Dot）** 或 **首页** | 第一 Tab；说明“Dot 是 Hermes 总管，可对话/看记忆” |
| Hermes | 不知道是助理还是模型 | **Hermes 助理** / **智能体** | 作为一级入口或首页快捷入口，不要藏在引擎选择器 |
| 对话 | 以为是和 Hermes 聊 | **对话**（保留）+ 顶部引擎说明 | 引擎选择器加“模型 API / 智能体”分组已有，但默认落模型 API，需更明确 |
| DSH | 缩写，不知道是桌面/工作台 | **DSH 工作台** | Tab/标题统一加“工作台” |
| DSH Server（原生） | 不知道和 DSH 桌面版区别 | **本机 DSH** | 与 DSH 桌面版区分 |
| DSH Mac（原生） | 不知道是 Mac 任务 | **Mac 工作台** | 任务/文件/会话 |
| DSH 桌面版（WebView/stock） | 技术黑话 | **远程桌面工作台** | WKWebView/stock/frontend 移到帮助 |
| 设备 | 以为包含 DSH 实例 | **设备与实例** 或把 DSH 实例并入 | 目前只列云服务器/Mac/Zero/MiTV/C152/P4X |
| 设置 | 找不到 DSH 配对/主题/通知 | **设置（连接与偏好）** | 加 DSH 实例/配对、主题、通知、账号连接中心 |

### 2.2 身份与数据：**Fail**

- **三套连接/身份**：Nexus App 登录用 `AppModel` Cookie/CSRF（`AppModel.swift:220-243`，`KeychainStore`）；Hermes 用独立 `HermesServerStore`/`KeychainCredentialStore` 与访问令牌（`HermesWorkspaceModel.swift:119-139`、`HermesConnectionSheet.swift:44-82`）；DSH 用独立 `DSHInstanceStore`（UserDefaults `nexus.dsh.instances.v1`）+ Keychain 配对码 + 每实例 `WKWebsiteDataStore`（`DSHInstanceStore.swift:182-184,217-257,392-416`）。三块不共享登录态；首次用户要配三次。
- **跨块可见性**：在 Nexus 设置里配的模型供应商不会自动成为 Hermes 模型；Hermes 模型设置在 `HermesSettingsView`（`HermesSettingsView.swift:89-124`）；DSH 模型在会话模型选择器（`DSHViews.swift:174-178` 等）；设备页不显示 DSH 实例；会话列表/搜索各自独立（Hermes `HermesSessionsView`、Dot `dotMessages`、DSH 原生/网页各自）。
- **登出残留**：`AppModel.clearCredentials()`（`AppModel.swift:251-273`）只清 Nexus 字段，不清 `DSHInstanceStore`/DSH Keychain/WebsiteDataStore，也不清 Hermes ServerStore/Keychain。退出登录后 DSH 实例、配对码、Web 登录态和 Hermes 服务器配置仍在；换人/共享设备时不是“退出全部”。这是身份与隐私的融合缺口。

### 2.3 一致性：**Fail**

- **颜色 token 是对齐的（好）**：Nexus `DesignSystem.swift:55-74`、Hermes `HermesTheme.swift:14-28`、DSH `DSHLegacyStyle.swift:10-22` 都是同一组浅/深色值；深浅色静态看一致。
- **页面外壳不一致**：Nexus 5 个 Tab 用 `NavigationStack` + `.nexusGlobalToolbar`（铃铛+齿轮，`RootView.swift:205-236`）；Hermes 工作区用自定义 header（服务器 chip、通知铃、新建、ellipsis 菜单，`HermesSessionsView.swift:146-198`）；DSH Hub 有 `NavigationStack` 但无铃铛/齿轮（`DSHHubView.swift:10-88`）；DSH 控制台是 `fullScreenCover` + 自定义顶栏（关闭/实例菜单/刷新/横屏/管理，`DSHConsoleView.swift:114-195`）。用户在三块之间会感觉换了一个 App。
- **文案/本地化不一致**：DSH 控制台仍有大量中文硬编码（`DSHConsoleView.swift:208` `accessibilityLabel("关闭")`、`:362` `Label("重试"...)`、`:580-582`、`:660`、`:683`、`:713`、`:716`、`:916`、`:939`、`:942`、`:1011-1016`、`:1034`；`DSHWebSession.swift:61-98` 错误文案；`DSHQRScanner.swift:145-158`），而检查器报 `hardcoded 0`（因为同名 key 在 catalog 存在，无法识别调用模块 bundle）。当前中文用户能看，但未来 en 会漏译，且与“全仓 hardcoded 0”的门禁结论不一致（见 A15）。
- **状态色/语气**：DSH 用 `Palette` 映射到 Nexus 色，状态色基本一致；但 DSH 的“离线”在控制台状态函数用 `p.bad`（`DSHConsoleView.swift:8-15`），Nexus `NexusTone.status` 对 offline 用 neutral（`DesignSystem.swift:109-116`），语义色不完全统一。

### 2.4 切换成本：**Fail**

- **三块切换**：Hermes↔DSH 原生需切“对话”Tab 再点引擎条再选引擎（2 次额外点击）；Hermes↔DSH 桌面需切 Tab + 点卡片/实例 + 关闭全屏（2–3 步）；DSH 原生↔DSH 桌面需从“对话”切回 DSH 再进控制台。**不满足“三块切换 ≤2 步”**。
- **草稿/重载**：Hermes 的 `draftsBySession` 只在内存（`HermesWorkspaceModel.swift:65,505-510`），`HermesWorkspaceView` 的 `@StateObject` 在 `ChatRootView` 切引擎时被移除（`HermesWorkspaceView.swift:22`、`ChatView.swift:22-40`）→ 切到 DSH/其他引擎再回来，Hermes 草稿与已加载模型状态丢失/重载。DSH 原生 `dsh`/`hermes` 草稿写 UserDefaults（`AppModel+Chat.swift:219-223`）；DSH 桌面会话池保留最多 3 个 warm session（`DSHWebSession.swift:1160-1211`），切回通常不重载，但超过 3 个实例会淘汰；DSH Mac 的“新建任务”输入只存在 `AppModel` 内存（`AppModel.swift:122-124`），重启即丢。`selectedTab` 不持久化（`AppModel.swift:25`），重启总回 Dot。

### 2.5 原 App 是否被架空：**Pass（有缺口）**

- 原 5 个 Tab 保留：Dot/对话/任务/工程/设备（`RootView.swift:47-62`）；原 DSH 原生 `DSHViews.swift` 保留（DSH Server/Mac）；Hermes 旧界面 `NEXUS_HERMES_UI_LEGACY` 回退保留（`ChatView.swift:27-33`）；原设置里的模型供应商保留（`SettingsView.swift:47-53`）。
- 缺口：原 DSH 的入口被拆成“DSH Hub 卡片”和“对话引擎选择器”两处；DSH 新 `DSHInstanceStore` 使用全新 UserDefaults/Keychain 命名空间，未看到旧 DSH 实例/配对迁移代码（`DSHInstanceStore.swift:182-184,392-416`）；原 App 用户升级后旧 DSH 会话/网页登录态不会自动出现。未发现原 Nexus 能力被删除。

### 2.6 首次使用：**Fail**

- 全局搜索无 `onboarding/welcome/欢迎/引导/首次` 的 UI 实现；首次启动只有 LoginView（服务器地址/访问口令/登录，`RootView.swift:100-174`），没有 3 屏欢迎或一页清单解释 Dot/Hermes/DSH。
- 默认落 Dot，但 Dot 没有“这是什么/另外两块在哪”的说明；Hermes 要自己发现“对话→引擎→Hermes”并另配令牌；DSH 要自己发现 DSH Tab（且 iOS16 没有）并进入控制台看 3 步配对说明。**按 03 技能“没有统一欢迎/引导”列 P1。**

### 2.7 错误与空态说人话：**Fail（有做得好的部分）**

- 好的部分：Hermes 空态/连接 banner（`HermesSessionsView.swift:257-289`、`HermesConnectionBanner.swift:23-71`）、DSH 未配对空态 3 步（`DSHConsoleView.swift:229-287`）、DSH 加载失败 overlay 有“重试/重新配对/管理实例”（`:336-397`）、DSH 扫码权限失败给“去设置/改用粘贴”（`DSHQRScanner.swift:145-158`）、Nexus `ErrorBanner` 带重试（`DesignSystem.swift:190-208`）。
- 说人话不足：DSH 首屏/空态大量内部术语（`WKWebView`、`stock`、`/?frontend=stock`、`43 位配对码`、`dsh1./dsh2.`、`CA`、`/mobile-access/discovery`，`DSHHubView.swift:46-49`、`DSHConsoleView.swift:253-261,683,688`、`DSHPreflight.swift:29-39`、`DSHPairing.swift:191-205`）；错误详情含 HTTP 409/429/500 与 `ns.localizedDescription`（`DSHWebSession.swift:65-98`）；API 错误直接透传服务端 `detail`/`error` 或 `String(describing: error)`（`APIClient.swift:18-21,107-116`）；离线启动无错误（`AppModel.swift:214-217`）；Hermes 令牌没有“怎么拿”的下一步（`HermesConnectionSheet.swift:44-82`）。

## 3. Nielsen 十条（pass/fail + 证据）

| # | 原则 | 判定 | 证据/说明 |
|---|---|---|---|
| 1 | 可见状态反馈 | **Pass\*** | 启动/加载/状态胶囊/连接 banner/DSH 状态点/加载 overlay：`RootView.swift:87-98`、`DesignSystem.swift:173-222`、`HermesConnectionBanner.swift:23-71`、`DSHConsoleView.swift:322-334`；例外：离线启动无状态说明（`AppModel.swift:214-217`，A11）。 |
| 2 | 符合真实世界语言 | **Fail** | Dot/DSH/stock/WKWebView/43 位配对码/dsh1/dsh2/HTTP 码等术语直接进首屏/空态/错误：`DSHHubView.swift:46-49`、`DSHConsoleView.swift:253-261,683,688`、`DSHWebSession.swift:65-98`、`DSHQRScanner.swift:145-158`。 |
| 3 | 用户可控可撤销 | **Pass\*** | 停止/取消/删除/清除/确认弹窗齐全：`ChatView.swift:585`、`DSHConsoleView.swift:472-489`、`SettingsView.swift:93-101`、`DevicesView.swift:133-148`；例外：登出不清 DSH/Hermes 凭据（`AppModel.swift:251-273`，A05）。 |
| 4 | 一致性与标准 | **Fail** | 三套页面外壳/头部/设置入口：`RootView.swift:205-236` vs `HermesSessionsView.swift:146-198` vs `DSHConsoleView.swift:114-195`；DSH 仍有硬编码中文，检查器无法发现（A14/A15）。 |
| 5 | 防错 | **Pass\*** | 删除/清除/停止/高风险动作二次确认、SecureField、HTTPS 强制、DSH 预检：`SettingsView.swift:93-101`、`DSHConsoleView.swift:472-489`、`AppModel.swift:223-227`、`DSHConsoleView.swift:858-863`；例外：DSH pair 深链直接 add 不预检（`DSHInstanceStore.swift:366-368`，A19）。 |
| 6 | 识别而非记忆 | **Fail** | Hermes 藏在“对话→引擎”，DSH 设置只在控制台，DSH 原生会话跳到“对话”，无统一引导：`ChatView.swift:54-70,112-202`、`DSHHubView.swift:27-42`、`DSHConsoleView.swift:114-195`、无 onboarding（A01/A03/A06/A10）。 |
| 7 | 灵活高效 | **Fail** | G1/G2/G3 步数、6 Tab/More 风险、引擎切换 2 步、DSH 配对 6+ 步：`RootView.swift:47-69`、`AppModel.swift:25,159-163`、`DSHConsoleView.swift:599-725`。 |
| 8 | 美观简洁 | **Fail（未验证）** | 无构建/截图，不能判 Pass；静态上 DSH 首屏/空态是大段技术说明（`DSHConsoleView.swift:253-264`），6 Tab + DSH 1280 桌面缩放有拥挤/可读性风险（`RootView.swift:47-69`、`DSHWebSession.swift:186-210`）。 |
| 9 | 错误恢复 | **Fail** | Hermes/DSH 有重试/重新配对（好），但离线启动回登录无错误、Hermes 令牌无获取路径、错误含 HTTP 码/技术详情：`AppModel.swift:214-217`、`HermesConnectionSheet.swift:44-82`、`DSHWebSession.swift:65-98`。 |
| 10 | 帮助与文档 | **Fail** | 无统一帮助/欢迎；只有 DSH 空态 3 步和 Hermes About（`HermesSettingsView.swift:135-143`）；Dot/Hermes/DSH 关系没有一页说明。 |

## 4. 统一问题表（状态=待修）

> 证据路径均相对 `/opt/data/worktrees/nexus-hermes-dsh-merge`。P0 为已确认问题；未构建/真机可能隐藏 P0，另见 §5/§7。

| 编号 | 模块/页面 | 现象 | 证据(路径:行号) | 严重度 | 为什么会伤害体验 | 具体改法 | 状态 |
|---|---|---|---|---|---|---|---|
| **A01** | 首次使用/全局 | 无统一欢迎/引导；首次只看到口令登录，默认落 Dot；不知道 Dot/Hermes/DSH 是什么、在哪 | `RootView.swift:100-174`、`:47-69`；`AppModel.swift:25`；全局搜索无 onboarding/welcome UI；DSH 空态 3 步仅在控制台内 `DSHConsoleView.swift:229-287` | **P1** | 新用户 60 秒内做不成第一件实事，直接流失或误以为只有登录页 | 加 3 屏或一页清单欢迎（Dot=总管/Hermes=助理/DSH=工作台）；首次进入各 Tab 给 1 行定位；可跳过 | 待修 |
| **A02** | 一级导航 | 6 个 tabItem（Dot/对话/任务/工程/设备/DSH）；iPhone TabBar 超 5 项通常折叠 More，DSH 排第 6 有被隐藏风险 | `RootView.swift:47-69`；`RELEASE-NOTES-0.8.0.md:13,17`；`docs/merge/NEXUS-MERGE-REPORT.md:13` | **P1** | DSH 入口可能根本不在首屏；6 个一级入口认知负担大 | 合并为 5 个一级入口（如“对话/工作台”承载 Hermes+DSH，或 DSH 放“对话”内分段）；真机确认 More 顺序；必要时自定义底部导航 | 待修 |
| **A03** | Hermes 入口 | Hermes 不是一级入口；默认引擎 `provider:deepseek`；需“对话→引擎→Hermes”3 步才进会话 | `AppModel.swift:159-163`；`ChatView.swift:22-40,54-70,112-202` | **P1** | G2 直接失败；Hermes 是本次主角却像隐藏功能 | 在首页/对话顶部提供 Hermes 快捷入口（最近使用/置顶）；首次默认或引导选 Hermes；保留引擎切换但不再作为唯一入口 | 待修 |
| **A04** | Hermes 连接 | 首次需另填 Hermes Gateway 地址+访问令牌，明确“不提供 OAuth”；默认还传入 Nexus 服务 URL；无令牌获取指引 | `ChatView.swift:32`；`HermesConnectionSheet.swift:22,44-82,107-121`；`HermesWorkspaceModel.swift:119-139`；catalog `servers.tokenHelp` | **P1** | 新用户卡在“访问令牌”空态，不知道去哪拿；与 Nexus 登录重复配置 | 统一身份：用 Nexus 登录换取 Hermes 连接，或内置 OAuth/PKCE；至少给“如何获取令牌”步骤+正确 Gateway 默认值 | 待修 |
| **A05** | 身份/登出 | 三套连接（Nexus cookie、Hermes token、DSH 配对）；登出只清 Nexus，不清 DSH/Hermes 凭据 | `AppModel.swift:251-273`；`HermesWorkspaceModel.swift:119-139`；`DSHInstanceStore.swift:182-184,392-416`；`DSHWebSession.swift:1160-1211` | **P1** | 用户以为退出登录，DSH 网页登录/配对码/Hermes 服务器配置仍在本机；共享设备隐私风险；三块配置不共享 | 提供“退出全部/清除本机连接”，登出时清 DSH WebsiteDataStore/Keychain 与 Hermes token；设置里显示三块连接状态 | 待修 |
| **A06** | DSH 入口架构 | DSH 板块只是跳板：原生 DSH Server/Mac 卡片跳到“对话”Tab；同一能力在“对话→引擎”也出现；返回要切 Tab | `DSHHubView.swift:27-42`；`ChatView.swift:34-38,112-117`；`RELEASE-NOTES-0.8.0.md:18` | **P1** | 用户点了 DSH 却离开 DSH 板块；重复入口增加记忆成本，切走切回不连贯 | 原生 DSH 会话/任务直接放在 DSH Tab 内（或把 DSH 作为“对话”内引擎并去掉 Hub 重复卡片）；只保留一个入口 | 待修 |
| **A07** | DSH/iOS16 | App 最低 iOS16，但 DSH Tab/深链仅在 iOS17+；iOS16 无任何入口或说明 | `RootView.swift:63-68`；`DSHHubView.swift:119-133`；`DSHInstanceStore.swift:362-364`；`project.yml:5`；`RELEASE-NOTES-0.8.0.md:47` | **P1** | iOS16 用户升级 0.8.0 后完全看不到 DSH，以为功能缺失；也无升级提示 | 在 iOS16 显示禁用态/说明“需 iOS17”，或明确把最低版本提到 17 并在更新说明告知；深链给出提示 | 待修 |
| **A08** | DSH 首屏/空态文案 | 入口/空态大量内部术语：WKWebView、stock、/?frontend=stock、43 位配对码、dsh1/dsh2、CA、/mobile-access/discovery | `DSHHubView.swift:46-49`；`DSHConsoleView.swift:253-261,683,688`；`DSHPreflight.swift:29-39`；`DSHPairing.swift:191-205` | **P1** | 新用户看不懂“DSH 是什么/为什么这么复杂”，像开发者工具而非产品 | 首屏只保留“DSH 工作台/远程桌面工作台/扫码配对”人话；技术细节收进“帮助/诊断”；术语表见 §2.1 | 待修 |
| **A09** | DSH 桌面版 | 强制桌面 1280px 视口，手机竖屏缩放后文字/点击目标小；文案承认“横屏更易读” | `DSHWebSession.swift:186-210`；`DSHConsoleView.swift:253-255`；`RELEASE-NOTES-0.8.0.md:46` | **P1** | 小屏/竖屏可读性和操作效率差；用户可能认为 DSH 在手机上不可用 | 优先接 DSH 移动适配（stock 前端保留桌面但可切响应式）；或默认提示横屏、提供缩放/焦点模式；SE/Pro Max 真机测 | 待修 |
| **A10** | 设置/DSH | App 设置没有 DSH 配对/主题/通知；DSH Tab 无齿轮/铃铛；`DSHSettingsCard` 定义未使用 | `SettingsView.swift:12-102`；`RootView.swift:205-236`；`DSHHubView.swift:10-88`；`DSHConsoleView.swift:1020-1041` | **P1** | 用户按习惯去“设置”找 DSH 配对/主题/通知找不到；DSH 用户也看不到运维消息 | 设置加“DSH 实例与配对/外观/通知”分区；DSH Hub 接 `.nexusGlobalToolbar` 或同等入口；删除/接线死代码 | 待修 |
| **A11** | 离线/登录态 | 有保存 cookie 但网络失败时 `bootstrap` 直接回 LoginView，无错误/重试；看起来像被登出 | `AppModel.swift:194-217`；`RootView.swift:14-15,146-149` | **P1** | 断网时用户被要求重新输入口令，且不知道是网络问题；容易误以为会话丢失 | 区分“离线但保留会话/网络错误/未登录”；显示网络 banner+重试；保留 cookie 并支持一键重连 | 待修 |
| **A12** | Hermes 草稿 | Hermes 草稿只存在内存；切到 DSH/其他引擎时 `HermesWorkspaceView` 被移除，草稿/加载态丢失 | `HermesWorkspaceModel.swift:65,505-510`；`HermesWorkspaceView.swift:22`；`ChatView.swift:22-40` | **P1** | 写一半切去看 DSH 回来就没了；直接伤害“切换不丢草稿”的融合要求 | 把 Hermes model 提升到 AppModel 生命周期或按 session 持久化草稿；切引擎不销毁；至少保留当前会话草稿 | 待修 |
| **A13** | 设备页/DSH | “设备”页只列云服务器/Mac/Zero/MiTV/C152/P4X，不显示 DSH 实例；`/api/devices` 失败时静默用旧数据、无错误/重试 | `DevicesView.swift:10-17,22,28-49`；`AppModel.swift:365-372` | **P1** | “看到自己的设备在线”找不到 DSH；设备离线/失败时用户不知道为什么没状态 | 设备页加入“DSH 实例”分区或把 DSH 实例并入；设备刷新失败显示错误+重试；G1 验收用 DSH 实例 | 待修 |
| **A14** | 页面外壳 | Nexus 用全局铃铛/齿轮，Hermes 自定义 header，DSH Hub 无工具栏，DSH 控制台自定义顶栏；三套设置入口/返回 | `RootView.swift:205-236`；`HermesSessionsView.swift:146-198`；`DSHHubView.swift:10-88`；`DSHConsoleView.swift:114-195` | **P1** | 三块像三个 App 拼接；设置/通知入口时有时无，用户需要重新学 | 抽共享页面外壳/工具栏契约；至少保证每块都有返回、设置、通知入口；DSH 控制台保留关闭但补设置/实例管理 | 待修 |
| **A15** | DSH 文案/检查器 | DSH 控制台/会话/扫码仍有大量硬编码中文；检查器报 hardcoded 0（同名 key 已存在于 catalog，无法识别模块 bundle） | `DSHConsoleView.swift:208,362,580-582,660,683,713,716,916,939,942,1011-1016,1034`；`DSHWebSession.swift:61-98`；`DSHQRScanner.swift:145-158`；检查器输出 `hardcoded=0` | **P2** | 中文用户暂时能看，但切 en 会漏译；门禁“0 硬编码”是假绿，后续回归难发现 | 全部 DSH 用户文案迁 `CoreL10n`；检查器按调用模块/要求 `CoreL10n` 校验，并补测试防止 raw `Text/Button/Label` 误判 | 待修 |
| **A16** | 错误文案 | 错误可能直接显示服务端 detail/error、`String(describing: error)`、HTTP 409/429/500、`ns.localizedDescription`；技术黑话进主提示 | `APIClient.swift:18-21,107-116`；`DesignSystem.swift:190-208`；`DSHWebSession.swift:65-98`；`DSHPreflight.swift:29-39` | **P2** | 用户看到英文/堆栈/状态码不知道下一步；与“原因+动作”要求不符 | 错误码→稳定人话+动作；原始 detail 折叠到“详情/诊断”；不要用 `localizedDescription` 做主文案 | 待修 |
| **A17** | DSH 首次添加 | DSH Hub 无实例时只能先点 `DSHHomeCard` 进入空控制台，再点“添加 DSH 实例”；多一步 | `DSHHubView.swift:53-54`；`DSHConsoleView.swift:46-57,229-287,266-270` | **P2** | 首次配对路径多一跳；空控制台再解释一遍“完整桌面版”增加负担 | 无实例时 Hub 卡片/按钮直接打开 `DSHAddInstanceView`；控制台空态保留作为兜底 | 待修 |
| **A18** | 导航状态 | `selectedTab` 不持久化，重启总回 Dot；当前所在引擎/板块不恢复 | `AppModel.swift:25`（无 UserDefaults 保存） | **P2** | 用户在 DSH/Hermes 用完退出，再开回 Dot，需要重新找 | 保存/恢复最后 Tab（或恢复上次会话上下文）；首次安装仍可 Dot | 待修 |
| **A19** | 深链 | Hermes 深链以 sheet 打开而非切换 Tab；DSH pair 深链直接 add 不预检；两处 `.onOpenURL` 并存 | `NexusApp.swift:19-24`；`DSHInstanceStore.swift:366-368`；`DSHConsoleView.swift:858-863`；`RootView.swift:24-31`；`RELEASE-NOTES-0.8.0.md:50,54` | **P2** | 深链行为与正常入口不一致；pair 深链坏地址直接进控制台才报错 | Hermes 深链切到“对话+Hermes”并保留 sheet 作为降级；DSH pair 深链走 preflight 或先确认；合并重复 URL 处理 | 待修 |
| **A20** | 帮助/About | 没有统一帮助页/术语表；只有 Hermes About 与 DSH 空态 3 步；Dot/Hermes/DSH 关系无入口说明 | `HermesSettingsView.swift:135-143`；`DSHConsoleView.swift:229-287`；全局无 help UI | **P2** | 用户遇到“DSH 是什么/怎么拿 Hermes token/设备在哪”只能猜 | 加“帮助/关于 Nexus”一页：三块定位、连接方式、术语对照、常见错误；设置里可直达 | 待修 |

**问题统计**：P0 **0**（已确认）；P1 **14**；P2 **6**。P0=0 只表示“静态未发现可证实的装不上/闪退/核心流程硬阻断”；**未构建/未真机可能隐藏 P0**（见 §5/§7）。

## 5. 设备与状态覆盖矩阵（静态 vs 待真机）

| 维度 | 静态检查 | 验证状态 |
|---|---|---|
| 浅色/深色 | 三套色板均 dynamic：`DesignSystem.swift:55-74`、`HermesTheme.swift:14-28`、`DSHLegacyStyle.swift:10-22` | **未截图/未真机**；不能判视觉通过 |
| 横屏 | `project.yml:50-53` 支持 Portrait+Landscape；DSH 控制台有旋转按钮（`DSHConsoleView.swift:146-147,177-180`） | 未真机；DSH 1280 桌面在横屏是否可读待验 |
| 小屏（SE）/大屏（Pro Max） | 无模拟器；6 Tab/More 与 DSH 1280 视口风险（A02/A09） | 未验证 |
| 首次启动/空态 | LoginView、各 Tab 空态、DSH 空控制台静态走查 | 未运行；G1/G2 结论基于代码 |
| 加载中/出错 | LoadingRow/ErrorBanner/DSH overlay/Hermes banner 静态存在 | 未运行；离线启动问题 A11 为代码路径 |
| 断网/未配对/已配对 | 断网 A11；DSH 未配对空态（`DSHConsoleView.swift:229-287`）；已配对状态由 DSH 控制台加载 | 未真机；配对 POST/隔离数据未验 |
| 键盘/滚动/下拉刷新/弹窗/返回/后台 | 代码有 `safeAreaInset`/`refreshable`/sheet/alert/`scenePhase` 隐私遮罩（`DSHConsoleView.swift:61-72`） | 未运行；键盘遮挡/返回手势/后台快照未验 |

## 6. 用户真机时重点看哪 3 处

1. **iPhone 实际 TabBar**：6 个 tabItem 是否折叠成“More”、DSH 是否还在一级可见；从首页到 DSH/Hermes 的真实点击数（A02/A03/A07）。
2. **首次使用 + 登出**：登录 → Hermes 令牌 → DSH 配对三步是否都能走通；退出登录后 DSH 网页/配对码、Hermes 服务器配置是否还在（A01/A04/A05/A11）。
3. **Hermes↔DSH 切换与 DSH 桌面版**：切到 DSH 再回 Hermes 草稿是否丢；DSH 1280 桌面在竖屏/横屏/SE 上的可读性；DSH 配对/错误态是否说人话（A06/A08/A09/A12）。

## 7. 技能清单打勾结果

- [x] 已完整阅读 `/opt/data/nexus-audit-skills/00-总则.md` 与 `/opt/data/nexus-audit-skills/03-奥特曼-易用性与融合.md`。
- [x] G1–G5 五条任务：起点/步骤/步数/阻塞/判定/证据（静态；无真机）。
- [x] 融合度 7 项逐项结论（入口/身份/一致性/切换成本/原 App/首次使用/错误空态），含能力清单与术语对照表。
- [x] Nielsen 十条逐条 pass/fail + 证据。
- [x] 统一问题表（编号/模块/现象/证据/严重度/为什么伤害/具体改法/状态=待修）。
- [x] 核心判断 4 句 + 真机重点 3 处。
- [x] 只读审计：未改代码、未提交、未推送、未碰其他 worktree/生产。
- [x] 本地化检查真实执行：`python3 tools/check_localization.py --root . --glossary docs/hermes-integration/zh-Hans-glossary.json --format text` → `OK (exit 0)`，`1620/1620`，`hardcoded 0`，`localized_literals=1156`，warnings 24；同时记录 DSH 硬编码盲区（A15）。
- [ ] **构建/截图/真机/模拟器**：Actions 计费阻断，未执行；无 IPA/截图/录屏（`RELEASE-NOTES-0.8.0.md:43`、`docs/merge/NEXUS-MERGE-REPORT.md:46-55`）。
- [ ] **设备矩阵完整实测**：仅静态走查，见 §5。

## 8. 验证证据与限制

- HEAD：`3c9ae175135885d0c9bfc12cc689d089599c33b8`；`git status --short` 无输出（只读）。
- 本地化检查输出：`OK localization check (source=zh-Hans, target=zh-Hans)`；`coverage: total=1620 translated=1620 missing=0 exempt=0 percent=100.0%`；`hardcoded: total=0 english=0 cjk=0 dynamic=0 other=0 localized_literals=1156`；`catalog ... 896/896`、`724/724`；warnings 24（技术/品牌名与 DSH 术语）。**注意**：`hardcoded 0` 不代表 DSH 所有用户文案已入 catalog，见 A15。
- **未验证项**：macOS 构建/XcodeGen/Widget/资源打包/真机安装/配对 POST/多实例隔离/WebView 1280 布局/扫码/相机麦克风权限/Live Activity/通知/深链冷热启动/横屏/键盘/深浅色截图。发布前必须按 `docs/merge/MAC-BUILD.md` 完成 macOS 构建与真机验收；本报告不将其计为通过。
