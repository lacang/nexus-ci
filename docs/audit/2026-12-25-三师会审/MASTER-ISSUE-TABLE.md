# Nexus 0.8.0 三师会审 · 统一问题表（MASTER）

- 审计对象：`lacang/nexus` 分支 `feat/nexus-hermes-dsh-merge`，工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`，HEAD `3c9ae175135885d0c9bfc12cc689d089599c33b8`（`3c9ae17`）。
- 输入：`jobs.md`（乔布斯，13 项）、`musk.md`（马斯克，23 项，含 441 条按钮/控件核对表）、`altman.md`（奥特曼，20 项）。原始报告未修改。
- 方式：只读合并去重；**未构建/未截图/未真机**（Actions 计费阻断，见 `docs/RELEASE-NOTES-0.8.0.md:43`、`docs/merge/NEXUS-MERGE-REPORT.md:46-55`）。所有 P1/P2 仍是静态审计结论，修复后必须按“复验方式”复验，未复验不得写“已验证”。
- 状态：全部 `待修`。P0=0 仅表示三份静态报告未发现可证实的装不上/闪退/核心流程硬阻断；未构建/真机可能隐藏 P0。
- 合并时工作树 `/opt/data/worktrees/nexus-hermes-dsh-merge` 已由修复 worker 占用（存在未提交改动）；本次只读三份报告，**未写入/修改工作树**，审计基线仍为 HEAD `3c9ae17`。

## 1. 结论先行（三师核心判断各 2–3 句）

**乔布斯（视觉与毛玻璃）**
1. 功能骨架已融合，但视觉仍是三个产品拼在一起：原 App 平底 plain List、Hermes grouped List、DSH 旧 Palette/渐变/旧圆角/teal CTA；设置、列表、背景在页面间来回切换。
2. 6 个 tabItem 让 DSH 入口被系统收进 More，和“明确 DSH 入口”目标相反；毛玻璃 6 处不统一，3 处是无穿栏的装饰模糊，2 处真实穿栏缺 tint/hairline。
3. 可读性硬伤：`textTertiary` 浅色约 2.92:1、深色约 2.84–3.51:1，`caption2` 11pt；DSH 隐私遮罩仅 `.ultraThinMaterial`，App Switcher 可能透出内容。先修 6 Tab、设计系统、毛玻璃/对比/隐私遮罩，再清 P2。

**马斯克（逻辑与按钮）**
1. 全 App 仍是三套壳拼在一起：Dot 与 Chat→Hermes 同名两套会话/状态，DSH 在 Tab/中心卡片/对话引擎/桌面版四入口重复，设置入口孤立。
2. 按钮不是大面积坏（328 个 Button 无空闭包/占位），但关键语义有硬伤：追问取消不通知服务端、登出/清连接/断开/清通知无确认、旧对话失败丢附件、编辑重发非原子、重试只清错误。
3. 空态常只告知不给出路：记忆是暂不可用假入口，未连接能力页无“去连接”，assistant 失败无重试；先收敛入口/修破坏性/失败语义/补状态出口，再清 P2。

**奥特曼（易用性与融合）**
1. 能力已合并，但用户看到 6 个入口、三套连接和三套设置，不是“一个 Nexus”；首次使用无统一引导，默认落 Dot。
2. G1/G2/G5 不达标：Hermes 藏在“对话→引擎”且首次要另配 Gateway 令牌，DSH 配对 6+ 步、iOS16 无入口；原生 DSH 能走但板块只是跳板，设备页不显示 DSH 实例。
3. 颜色 token 已对齐、多数空态/错误有重试是好的基础；应先统一入口/设置/身份，再处理 DSH 黑话与 1280px 桌面缩放，最后真机验证。

## 2. 原始统计与合并统计

### 2.1 原始报告统计

| 报告 | 原始条目 | P0 | P1 | P2 | 备注 |
|---|---:|---:|---:|---:|---|
| 乔布斯 `jobs.md` | 13 | 0 | 6 | 7 | J-01–J-06 P1；J-07–J-13 P2 |
| 马斯克 `musk.md` | 23 | 0 | 10 | 13 | M-01–M-10 P1；M-11–M-23 P2；441 条按钮/控件记录，无空闭包/死按钮，1 个假入口 M-06 |
| 奥特曼 `altman.md` | 20 | 0 | 14 | 6 | A-01–A-14 P1；A-15–A-20 P2；G1/G2/G5 不通过，G3/G4 部分通过 |
| **合计** | **56** | **0** | **30** | **26** | 三份均静态；无构建/截图/真机 |

### 2.2 合并去重后统计

| 主题 | 条目数 | P1 | P2 | 说明 |
|---|---:|---:|---:|---|
| A. 入口 / 导航 / 融合 | 12 | 9 | 3 | N-01–N-12 |
| B. 视觉 / 全局毛玻璃 / 设计系统 | 12 | 5 | 7 | N-13–N-24 |
| C. 按钮 / 逻辑 / 状态 | 19 | 8 | 11 | N-25–N-43 |
| D. 易用性 / 引导 / 错误 | 3 | 2 | 1 | N-44–N-46 |
| E. 本地化 / 文案 / 检查器 | 2 | 0 | 2 | N-47–N-48 |
| **合计** | **48** | **24** | **24** | **P0=0**；56 原始条目 → 48 条统一问题（M-21 拆到 N-02/N-12；其余合并见各行的“原编号”） |

- 去重/合并净减少 8 条（56→48）；主要合并：6 Tab/DSH 多入口（J-01/M-01/A-02/A-06 → N-01）、页面外壳（J-02/A-14 → N-13）、设置入口（M-03/A-10 → N-06）、首次使用/帮助（A-01/A-20 → N-07）、iOS16/深链（A-07/M-21 → N-02，A-19/M-21 → N-12）、Hermes 连接/能力页（A-04/M-07 → N-27）。
- 合并原则：同根因/同修复面合并；不同用户影响、不同模块或不同证据的独立问题保留。每条至少保留一个原始编号；M-21 因同时涉及 iOS16 与深链行为，在 N-02/N-12 两处引用。
- 三师都确认的交叉项：入口/导航（N-01/N-02/N-03/N-04/N-06/N-07）、三套视觉（N-13/N-17）、毛玻璃/可读性/隐私（N-14/N-15/N-16）、设置孤立（N-06）、关键按钮语义（N-25/N-26/N-28/N-29/N-30）。

## 3. 统一问题表（按主题分组；状态=待修）

> 复验方式图例：`静态对照`=代码/diff/行号核对；`单测`=`swift test`/`NexusSelfTest`/逻辑 harness；`本地化`=`check_localization` exit 0 + catalog/调用核对；`安全扫描`=`check_secrets` errors 0；`构建`=macOS Xcode 16.4/XcodeGen 2.49.1 无签名 IPA；`真机`=模拟器/真机点按、截图、深浅色/横屏/键盘/后台。所有项当前均无构建/真机结果，修复后必须复验并回填“已验证”。

### 3.A A. 入口 / 导航 / 融合

| 编号 | 原编号(J/A/M) | 模块/页面 | 现象（合并同义项，保留不同证据） | 证据（文件:行号/报告） | 严重度 | 为什么会伤害体验 | 具体改法（融合三师，可执行参数/方案） | 负责人 | 状态 | 复验方式 |
|---|---|---|---|---|---|---|---|---|---|---|
| **N-01** | J-01 / M-01 / A-02 / A-06 | 导航壳 / DSH 入口 | 6 个 tabItem（Dot/对话/任务/工程/设备/DSH）；iPhone TabBar 超 5 项折叠 More；DSH 同时有 Tab、Hub 原生卡片、对话引擎、桌面版卡片；原生 DSH 会话/任务实际跳到“对话”Tab，DSH 板块只是跳板。 | RootView.swift:47-69；DSHHubView.swift:27-42,53-54；ChatView.swift:34-38,112-117；RELEASE-NOTES-0.8.0.md:13,17-18；NEXUS-MERGE-REPORT.md:13 | **P1** | DSH 入口可能根本不在首屏；重复入口和跳 Tab 让用户不知道自己在哪、回来要重找；直接违背“明确 DSH 入口”。 | 收敛到 5 个一级入口（建议 Dot/对话/任务/DSH/更多，工程+设备进“更多”或首页分区）；DSH 只保留一个主入口，Hub 内直接承载原生 DSH Server/Mac + 桌面版，不再跳“对话”；从对话引擎移除 DSH Server/Mac（或反之移除 Hub 卡片）；真机确认 More 顺序。 | 主控 | 待修 | 静态对照 + 构建 + 真机 |
| **N-02** | A-07 / M-21 | iOS 版本 / DSH 深链 | App 最低 iOS16.0，但 DSH Tab/控制台/深链仅 iOS17+；iOS16 无入口、无说明；DSH 深链静默忽略。 | RootView.swift:63-68,24-29；DSHHubView.swift:119-133；DSHInstanceStore.swift:362-364；project.yml:5；RELEASE-NOTES-0.8.0.md:47 | **P1** | iOS16 用户升级 0.8.0 后完全看不到 DSH，像功能缺失；DSH 深链像坏链接。 | 产品二选一：把最低版本明确提到 iOS17 并在更新说明/Info 告知；或保留 iOS16 但显示禁用态“DSH 需 iOS17”并给深链提示。更新 project.yml/RootView/DSHHub/DSHInstanceStore 与发布说明，补 iOS16 验证。 | 主控 | 待修 | 静态对照 + 构建 + 真机 |
| **N-03** | M-02 | Dot / 对话→Hermes | Dot Tab 与“对话→Hermes”是两套会话/状态/连接/草稿；两处都叫 Hermes，引擎说明还称“Dot 复用同一会话与记忆”，实际后端与状态不同。 | DotView.swift:63,241-244；AppModel+Dot.swift:19,68,85,120；ChatView.swift:26-33,113；HermesSessionsView.swift:39-108 | **P1** | 用户以为聊天记录互通，实际在 Dot 发的消息不在 Hermes 工作区；两处在线状态可能一在线一离线，破坏信任。 | 只保留一个 Hermes 对话入口（以 Chat→Hermes 新工作区为准）；Dot 改为只读总览（状态/简报/记忆）+“进入 Hermes 对话”，移除 Dot composer/新会话或明确分流；统一命名“Hermes（个人总管）/Dot 简报”；若保留旧接口，合并展示并标注。 | 主控 | 待修 | 静态对照 + 单测 + 构建 + 真机 |
| **N-04** | A-03 | Hermes 入口 / 默认引擎 | Hermes 不是一级入口；默认引擎为 provider:deepseek；需“对话→引擎→Hermes”3 步才进工作区，首次发送 ≥4 步；G2 不达标。 | AppModel.swift:159-163,25；ChatView.swift:22-40,54-70,112-202 | **P1** | Hermes 是本次主角却像隐藏功能；新用户不知道点引擎才能进入。 | 在首页/对话顶部提供 Hermes 快捷入口（最近使用/置顶）；首次引导默认或推荐 Hermes；保留引擎切换但不再作为唯一入口；验收从首页 ≤2 步进入 Hermes 会话。 | 主控 | 待修 | 静态对照 + 构建 + 真机（G2 走查） |
| **N-05** | A-05 | 身份 / 登出 | 三套连接：Nexus cookie/CSRF、Hermes token/ServerStore、DSH pairing/Keychain/WebsiteDataStore；登出只清 Nexus，不清 DSH/Hermes 凭据。 | AppModel.swift:251-273；HermesWorkspaceModel.swift:119-139；DSHInstanceStore.swift:182-184,392-416；DSHWebSession.swift:1160-1211 | **P1** | 用户以为退出登录，DSH 网页登录/配对码/Hermes 服务器配置仍在本机；共享设备隐私风险；三块配置要配三次。 | 提供“退出全部/清除本机连接”，清 DSH Keychain + WebsiteDataStore + Hermes token/ServerStore；设置里显示三块连接状态；登出加二次确认（与 N-26 一起）；补安全/隐私验证。 | 主控 | 待修 | 单测 + 安全扫描 + 构建 + 真机 |
| **N-06** | M-03 / A-10 | 设置 / Hermes / DSH | 全局设置只有连接/版本/模型供应商/本机安全/SideStore/退出；Hermes 设置在 Hermes 工作区 ellipsis；DSH 实例管理在控制台，DSHSettingsCard 定义未使用；DSH Tab 无齿轮/铃铛。 | RootView.swift:205-236；SettingsView.swift:12-102；HermesWorkspaceView.swift:57-58；HermesSessionsView.swift:171-191；DSHConsoleView.swift:1020-1041；DSHHubView.swift:10-88 | **P1** | 用户按习惯去全局设置找 Hermes 连接/模型/技能/记忆与 DSH 配对，找不到；DSH 用户也看不到运维消息；死代码增加维护分叉。 | 全局 Settings 增加“智能体/连接”分区：Hermes 设置直达、DSH 实例管理、主题/通知；DSH Hub 接 `.nexusGlobalToolbar` 或同等入口；Hermes 工作区只保留连接/诊断快捷项；删除或接线 DSHSettingsCard。 | 主控 | 待修 | 静态对照 + 构建 + 真机 |
| **N-07** | A-01 / A-20 | 首次使用 / 帮助 | 无统一欢迎/引导/帮助；首次仅 LoginView；无 Dot/Hermes/DSH 关系说明；只有 Hermes About 与 DSH 空态 3 步。 | RootView.swift:100-174；AppModel.swift:25；HermesSettingsView.swift:135-143；DSHConsoleView.swift:229-287；全局搜索无 onboarding/welcome UI | **P1** | 新用户 60 秒内做不成第一件实事，误以为只有登录页；三块关系只能靠猜。 | 加 3 屏或一页清单欢迎（Dot=总管、Hermes=助理、DSH=工作台），首次进入各 Tab 给 1 行定位；加“帮助/关于 Nexus”页（术语/连接/常见错误）；可跳过。 | 主控 | 待修 | 静态对照 + 构建 + 真机 |
| **N-08** | A-13 | 设备页 / DSH 实例 | “设备”页只列云服务器/Mac/Zero/MiTV/C152/P4X，不显示 DSH 实例；`/api/devices` 失败静默用旧数据、无错误/重试。 | DevicesView.swift:10-17,22,28-49；AppModel.swift:365-372 | **P1** | “看到自己的设备在线”找不到 DSH；设备失败时用户不知道为什么没状态；G1 不达标。 | 设备页增加 DSH 实例分区（或把 DSH 实例并入“设备与实例”）；fetchDevicesLegacy 暴露错误+重试；加载/失败态显示；G1 验收包含 DSH 实例。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |
| **N-09** | A-09 | DSH 桌面版可读性 | 强制 1280px 桌面视口；手机竖屏缩放后文字/点击目标小；文案承认“横屏更易读”。 | DSHWebSession.swift:186-210；DSHConsoleView.swift:253-255；RELEASE-NOTES-0.8.0.md:46 | **P1** | 小屏/竖屏可读性与操作效率差，用户可能认为 DSH 在手机上不可用。 | 优先接 DSH 移动适配（stock 桌面保留但可切响应式）；或默认横屏提示 + 缩放/焦点模式；SE/Pro Max 竖屏/横屏真机测。 | 待定 | 待修 | 构建 + 真机（SE/Pro Max） |
| **N-10** | A-18 | 导航状态 | selectedTab 不持久化，重启总回 Dot；当前板块/引擎上下文不恢复。 | AppModel.swift:25 | **P2** | 用户在 DSH/Hermes 用完退出再开回 Dot，需要重新找。 | 保存/恢复最后 Tab（或上次会话上下文）；首次安装仍可 Dot；测试冷启动。 | 修复组 | 待修 | 单测 + 静态对照 + 真机 |
| **N-11** | A-17 | DSH 首次添加 | DSH Hub 无实例时只能先点 DSHHomeCard 进空控制台，再点“添加 DSH 实例”；多一步。 | DSHHubView.swift:53-54；DSHConsoleView.swift:46-57,229-287,266-270 | **P2** | 首次配对路径多一跳；空控制台再解释一遍“完整桌面版”增加负担。 | 无实例时 Hub 卡片/按钮直接打开 DSHAddInstanceView；控制台空态保留兜底。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |
| **N-12** | A-19 / M-21 | 深链 | Hermes 深链以 sheet 打开且无显式关闭；DSH pair 深链直接 add 不预检；RootView/NexusApp 两处 onOpenURL 并存。 | NexusApp.swift:19-24；DSHInstanceStore.swift:366-368；DSHConsoleView.swift:858-863；RootView.swift:24-31；RELEASE-NOTES-0.8.0.md:50,54 | **P2** | 深链行为与正常入口不一致；pair 坏地址直接进控制台才报错；sheet 退出靠手势。 | HermesRootView 加 toolbar“关闭”并显式 dismiss；Hermes 深链切到“对话+Hermes”，sheet 仅降级；DSH pair 深链走 preflight 或先确认；合并 URL 处理。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |

### 3.B B. 视觉 / 全局毛玻璃 / 设计系统

| 编号 | 原编号(J/A/M) | 模块/页面 | 现象（合并同义项，保留不同证据） | 证据（文件:行号/报告） | 严重度 | 为什么会伤害体验 | 具体改法（融合三师，可执行参数/方案） | 负责人 | 状态 | 复验方式 |
|---|---|---|---|---|---|---|---|---|---|---|
| **N-13** | J-02 / A-14 | 页面外壳 / 列表背景 | 三套列表/背景/头部/工具栏：Hermes 默认 grouped List；Nexus/DSH Server plain+nexusBackground；DSH Form+渐变；DSH Hub 平底、控制台渐变；Nexus 全局铃铛/齿轮、Hermes 自定义 header、DSH 控制台自定义顶栏、DSH Hub 无工具栏。 | HermesSettingsView.swift:50,145-165；HermesNotificationCenter.swift:326；SettingsView.swift:104-106；DSHViews.swift:431-433；DSHConsoleView.swift:601,707-708,901,933-934,114-195；DSHLegacyStyle.swift:36-39；DSHHubView.swift:86；RootView.swift:205-236；HermesSessionsView.swift:146-198 | **P1** | 从设置/通知到 DSH 管理页，行背景、圆角、分组、底色、工具栏都在变；用户立即感觉三个 App 拼在一起，设置/通知入口时有时无。 | 以基线 DesignSystem 为唯一来源：全部 plain List + scrollContentBackground(.hidden) + Color.nexusBackground（或统一 grouped，二选一）；删除渐变 NexusBackground；DSH Form 改自定义 plain 卡片；抽共享页面外壳/工具栏契约（每块都有返回/设置/通知）。 | 主控 | 待修 | 静态对照 + 构建 + 真机（浅/深色） |
| **N-14** | J-03 | 底部输入栏 / 毛玻璃 | 6 处 composer：5 处 .ultraThinMaterial + 1 处 .thinMaterial 分裂；3 处 sibling 布局无穿栏却装饰性模糊；Dot/Hermes 真实穿栏无 tint/顶部细线。 | ChatView.swift:223-245,461,627-637,780；DotView.swift:45,278；CodexView.swift:25-26,208；DSHViews.swift:145-170,239；HermesConversationView.swift:154-156；HermesComposerView.swift:168 | **P1** | 同一控件两种材质、部分 blur 无层级意义；真实穿栏对比不稳；多余 GPU 开销。 | 抽共享 ComposerBar：有穿栏用 .regularMaterial + 顶部 0.5pt nexusSeparator.opacity(0.6) + 25–35% nexusBackground tint；无穿栏改不透明 Color.nexusBackground/surface 并移除材质；全 App 一套参数，滚动验证 4.5:1。 | 修复组 | 待修 | 静态对照 + 构建 + 真机（滚动/对比） |
| **N-15** | J-04 | 三级文字对比 | textTertiary 浅色 #8E8E93 on #F2F2F7 ≈2.92:1（on #FFF 3.26:1）；深色 #636366 on #000 ≈3.51:1（on #1C1C1E 2.84:1）；用于 placeholder/时间戳/副文/11–13pt 小字。 | DesignSystem.swift:62；HermesTheme.swift:21；HermesComposerView.swift:88,133,156,322；HermesMessageViews.swift:126,145,148,265,301；DesignSystem.swift:411,421,423；DSHHubView.swift:73,110 | **P1** | 小字在浅/深背景都低于 4.5:1；placeholder 和状态元信息难读，属可读性/无障碍硬伤。 | tertiary 提到至少 secondary 对比：浅 #6C6C70（4.69:1 on bg）、深 #98989F（7.33:1 on black）；tertiary 只留非文字图标/装饰；逐处复核 11–13pt 小字。 | 修复组 | 待修 | 静态对照 + 构建 + 真机（对比度） |
| **N-16** | J-05 | DSH 隐私遮罩 | App 切后台/App Switcher 时整屏只盖 .ultraThinMaterial，底层 DSH 页面内容仍可辨；不是隐私遮挡。 | DSHConsoleView.swift:61-68 | **P1** | App Switcher 快照可能泄露 DSH 会话/文件/实例信息；与隐私遮罩目的相反。 | 改实色 Color.nexusBackground 全屏（推荐），或 .regularMaterial + Color.nexusBackground.opacity(0.7) scrim；保留锁图标/文案；真机验证 App Switcher 快照不可读。 | 修复组 | 待修 | 静态对照 + 构建 + 真机（App Switcher） |
| **N-17** | J-06 | DSH 旧 Palette / 圆角 / CTA | DSH 仍用旧 Palette：teal Palette.accent 当主 CTA/选中态；卡片 radius 10/12/14/16/18、padding 12/14/16 混用；与全局蓝 accent 冲突。 | DSHLegacyStyle.swift:16,44-47；DSHConsoleView.swift:243,382-383,436-437,562-563,985,1002-1003；DSHHubView.swift:76,113；DesignSystem.swift:63；HermesTheme.swift:22 | **P1** | DSH 像内部旧 App 移植件；teal 主按钮与全局蓝色 CTA 冲突；同一 DSH 列表卡片半径/内边距不统一。 | 以基线 token 重写 DSH：主 CTA/选中/链接用 Color.nexusAccent（nexusAgentDsh 仅图标/状态/徽标）；卡片统一 NexusRadius.lg 16 或 md 12（二选一）；padding 统一 12/16；移除 LegacyStyle 或只保留透明 shim；Hub/Console 共用卡组件。 | 主控 | 待修 | 静态对照 + 构建 + 真机 |
| **N-18** | J-07 | DSH 空态主按钮对比 | 浅色模式按钮文字固定 Color.black 压在 p.accent #0B6E7F 上 ≈3.55:1；深色 10.56:1。 | DSHConsoleView.swift:266-275 | **P2** | 浅色主行动文字不达 4.5:1，重要入口发灰/难读。 | 不写死黑色：浅色用 Color.white（on #0B6E7F ≈5.68:1），深色用 Color.black（on #40C8E0 ≈10.56:1）；或 .borderedProminent + .tint(p.accent) 让系统选对比色；或改全局蓝。 | 修复组 | 待修 | 静态对照 + 构建 + 真机（浅/深色） |
| **N-19** | J-08 | Hermes 应用内通知横幅 | 浮动横幅用不透明 surface、radius 12、shadow 0.12/radius 8/y 2；未用 .regularMaterial/.thickMaterial，参数低于浮层线。 | HermesNotificationCenter.swift:239-241,268-279 | **P2** | 横幅像普通卡片悬在内容上，圆角/阴影不足，层级不够“浮”；浅/深背景切换可能融合/发灰。 | .regularMaterial（或 .thickMaterial）+ radius 16 + 1pt warning.opacity(0.35) 描边 + shadow black.opacity(0.12), radius 18, y 6；保持 padding；真机确认顶部安全区。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |
| **N-20** | J-09 | DSH 顶栏 / 实例卡图标 | 自绘按钮命中区 32–36pt（低于 44pt）；同栏图标权重混用（subheadline semibold/body/10pt semibold）；DSH Mac 原生卡与 DSH 桌面控制台卡都用 desktopcomputer。 | DSHConsoleView.swift:127-129,155-156,169,174,178,182,186,554-555,557,981；DSHHubView.swift:38 | **P2** | 横屏/小屏误触；图标粗细不一显松散；用户分不清“DSH Mac 原生”与“DSH 桌面版”。 | 按钮 44×44 命中区（视觉可 34pt，contentShape 扩大）；同栏统一 .body.weight(.medium) 或系统 toolbar；DSH 桌面卡改 macwindow/globe，Mac 原生保留 desktopcomputer。 | 修复组 | 待修 | 静态对照 + 构建 + 真机（横屏/小屏） |
| **N-21** | J-10 | 空态 / 错误态样式 | 三套空态：Nexus iOS17 ContentUnavailableView、Hermes 自绘 icon30、DSH 自绘 56pt hero；DSH 实例/添加/编辑错误是 .caption 红字，加载失败是大卡片；Nexus/Hermes 用 banner。 | DesignSystem.swift:232-238,190-208；HermesTheme.swift:199-223,133-162；DSHConsoleView.swift:236-286,279-281,441-443,702-704,336-386 | **P2** | 同类状态三种长相；DSH 错误弱化成一行小字容易被忽略；融合观感不一致。 | 抽共享 EmptyState（统一自绘或统一系统）+ ErrorBanner；DSH 空态改共享组件；实例/添加/编辑错误用 ErrorBanner（可带重试）；加载失败大卡片复用同一错误组件。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |
| **N-22** | J-11 | Hermes 回到底部按钮 | 浮动按钮 Circle().fill(surface)，无描边/阴影/材质；叠在白色用户气泡/卡片上边界消失。 | HermesConversationView.swift:157-168（:165 fill） | **P2** | 浮动控件与内容同色时看不见；层级不清，触达感弱。 | 加 1pt separator.opacity(0.6) 描边 + shadow black.opacity(0.12), radius 8, y 2；或 .background(.regularMaterial, in: Circle()) + 同描边；图标保持 accent。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |
| **N-23** | J-12 | 辅助字号 caption2 | caption2 直接映射 Font.caption2（11pt），低于辅文 ≥12pt；大量状态 badge/时间戳/通知/DSH 状态使用。 | DesignSystem.swift:144,411,421；HermesTheme.swift:92；DSHHubView.swift:66；DSHConsoleView.swift:330,514,527；HermesComposerView.swift:51,56,155；HermesNotificationCenter.swift:348,359 | **P2** | 11pt 在 iPhone 上偏小，叠加 tertiary 低对比更难读；无障碍字号下层级乱。 | NexusFont.caption2/HermesFont.caption2 改 Font.caption（12pt）或至少 Font.system(size:12)；caption 保持 12pt、footnote 13pt；复核 status pill 高度/内边距。 | 修复组 | 待修 | 静态对照 + 构建 + 真机（动态字号） |
| **N-24** | J-13 | DSH 顶栏 98% 背景 | 顶栏/空态顶栏用 p.bg.opacity(0.98) + 0.5pt 线，既非系统 bar 也非 ultraThinMaterial；接近不透明硬切；两条顶栏重复实现。 | DSHConsoleView.swift:190-193,220-223 | **P2** | 与全局玻璃/系统导航语言不一致；0.98 半透明可能 2% 色差/边缘发脏；两条顶栏维护分叉。 | 无穿栏直接用实色 p.bg（建议 Color.nexusBackground）并保留 0.5pt 分隔；若要玻璃：.regularMaterial + 35% bg tint + hairline；抽共享顶栏组件。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |

### 3.C C. 按钮 / 逻辑 / 状态

| 编号 | 原编号(J/A/M) | 模块/页面 | 现象（合并同义项，保留不同证据） | 证据（文件:行号/报告） | 严重度 | 为什么会伤害体验 | 具体改法（融合三师，可执行参数/方案） | 负责人 | 状态 | 复验方式 |
|---|---|---|---|---|---|---|---|---|---|---|
| **N-25** | M-04 | Hermes 追问卡片 / 取消 | 追问卡片“取消”只改本地 interactionStore.cancel，不发送 clarify.respond/取消 RPC；卡片消失但服务端可能仍等输入，且无失败提示。 | HermesInteractionViews.swift:275-282；HermesWorkspaceModel.swift:1029-1033；HermesClient+Actions.swift:712-715；InteractionStore.swift:376-392 | **P1** | 用户以为取消成功，服务端仍等；当前轮次卡到超时或在另一端又弹请求，属“看起来能点但没完成”的核心误导。 | 取消时发 clarify.respond（outcome="cancelled"）并走错误/结算；若协议不支持，隐藏按钮或改为“暂不回答（仅收起）”；补失败提示与 fake/live 测试。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机（fake/live） |
| **N-26** | M-05 | 破坏性操作确认 | 登出、清连接、断开、清全部通知均立即执行无二次确认；forgetActiveCredentials 用 try? 吞 Keychain 错误。 | RootView.swift:197；SettingsView.swift:94-99；HermesConnectionSheet.swift:85-90；HermesServersView.swift:42-56；HermesNotificationCenter.swift:400-406；HermesWorkspaceModel.swift:255-274 | **P1** | 违反破坏性操作二次确认；误点清掉 Keychain/登录态、断开会话或清空未读通知；try? 失败无反馈。 | 统一 confirmationDialog/alert 写清后果；执行中 disabled+loading；forgetActiveCredentials 返回错误并展示；清通知提供确认/撤销；登出加确认（与 N-05 一起）。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-27** | A-04 / M-07 | Hermes 未连接 / 令牌 / 能力页 | 首次需另填 Hermes Gateway 地址+访问令牌，明确不提供 OAuth；默认还传入 Nexus 服务 URL；未连接时自动化/MCP/技能/插件/配置/模型六页只写“请先连接服务器”无连接按钮/banner。 | ChatView.swift:32；HermesConnectionSheet.swift:22,44-82,107-121；HermesWorkspaceModel.swift:119-139；HermesAutomationsView.swift:18-23,50-57；HermesMCPView.swift:17-22；HermesSkillsView.swift:27-32；HermesPluginsView.swift:16-21；HermesConfigEnvView.swift:16-21；HermesModelSettingsView.swift:32-37 | **P1** | 新用户卡在访问令牌空态、不知道去哪拿；能力页空态无出口，容易误判功能坏了；与 Nexus 登录重复配置。 | 统一身份：用 Nexus 登录换 Hermes 连接或内置 OAuth/PKCE；至少给令牌获取步骤+正确 Gateway 默认值；能力页空态接收“去连接”闭包，统一显示 HermesConnectionBanner 登录/诊断动作；未配置时隐藏必失败请求。 | 主控 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-28** | M-08 | 旧对话发送失败丢附件 | ModelChatView/旧 HermesChatView/DSHServerView 发送或新建失败仍无条件清空待发图片/文件；新会话失败也清空。 | ChatView.swift:442-446,761-765,859-865；DSHViews.swift:221-224；AppModel+Chat.swift:228-232,237-241；AppModel+Providers.swift:159-166 | **P1** | 选了图片/文件后发送失败，附件选择被清空，需要重新选（尤其大文件/多图）；属输入丢失。 | send/sendProvider/newSession 返回成功/Result；仅在成功后清空附件；失败保留+错误+重试；发送中禁用按钮/loading；同步 DSHServerView/HermesChatView。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-29** | M-09 | Hermes 编辑重发 | editResend 先 rewind 再 send，send 失败无回滚；原消息/后续分支可能丢失；sheet 只留错误。 | HermesWorkspaceModel.swift:978-998；HermesInteractionViews.swift:476-495 | **P1** | 弱网/权限失败时“编辑失败”但对话已回退，原消息可能丢，属数据丢失级风险。 | rewind+send 可回滚：保存原消息与后续状态；send 失败恢复/提示；或后端原子 edit/resend；失败时明确“原消息已回退”，禁用重复提交。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-30** | M-10 | Hermes 重试语义 | 语音/TTS 错误条“重试”只 clearError；assistant 失败无重试入口；会话级错误“重试”只 openSession 重载不重发。 | HermesConversationView.swift:47-60,192-197；HermesComposerView.swift:62-65；HermesMessageViews.swift:135-136 | **P1** | 文案与行为不一致；用户点“重试”只关错误，TTS/语音不会重试；assistant 失败无法重试。 | speech/voice 提供真实重试/重新播放，或把按钮改成“关闭”；assistant 失败提供重试（重发/继续生成）或明确操作；会话级错误按来源绑定 retry 而非统一 openSession；补 UI 测试。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-31** | M-06 | Hermes 记忆假入口 | Hermes 设置“记忆”NavigationLink 点进去只有“记忆管理暂不可用…待接口接入”，无任何可操作内容。 | HermesSettingsView.swift:120-123；HermesMemoryView.swift:10-15；Localizable.xcstrings memory.unavailable.title/description | **P1** | 假入口浪费路径、显得功能未完成；技能要求假入口列 P1 并隐藏或做真。 | 记忆 API 可用前从 Hermes 设置隐藏该行（或禁用行+“未开放”标签不可点）；接口接入后再做真实只读/搜索/编辑/删除。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |
| **N-32** | A-12 | Hermes 草稿 / 引擎切换 | draftsBySession 只在内存；切到 DSH/其他引擎时 HermesWorkspaceView 从视图树移除，@StateObject 销毁，草稿/加载态丢失；DSH Mac 新建任务输入只在 AppModel 内存。 | HermesWorkspaceModel.swift:65,505-510；HermesWorkspaceView.swift:22；ChatView.swift:22-40；AppModel.swift:122-124 | **P1** | 写一半切去看 DSH 回来就没了；直接伤害“切换不丢草稿”。 | 把 Hermes model 提升到 AppModel 生命周期或按 session 持久化草稿；切引擎不销毁；至少保留当前会话草稿；DSH Mac 任务输入按需持久化；真机验证切换/后台。 | 主控 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-33** | M-11 | 文件浏览器上传 | 上传成功只设置 uploadMessage，不调用 load()；当前 listing 仍旧，新文件要手动刷新。 | SharedViews.swift:612-633 | **P2** | 用户看到“已上传”但列表没文件，会怀疑失败并重复上传。 | 上传成功后 await load()，可高亮新文件；失败保留错误+重试；上传中禁用按钮。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-34** | M-12 | 新建会话防连点 | HermesSessionsView 新建/空态新建无 in-flight guard；ModelChat/HermesChat 的 +、DSHServerView +/创建、Codex 新建均无 busy/disabled。 | HermesSessionsView.swift:158-170,275-287；HermesWorkspaceModel.swift:669-683；ChatView.swift:283-289,666-672；DSHViews.swift:318-324,368-378；CodexView.swift:262-268 | **P2** | 连点产生多个空会话，服务端/侧栏被脏数据污染，需手动删除。 | HermesWorkspaceModel 加 isCreatingSession + in-flight guard；所有新建按钮 disabled+ProgressView；DSH 加 isCreating；幂等 request_id 并测试。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-35** | M-13 | DSH 添加实例校验 | 未填配对内容时保存仍可点；错误出现在 Form 底部 Section，无自动滚动/聚焦，小屏键盘遮挡时看不到。 | DSHConsoleView.swift:695-705,715-719,832-848 | **P2** | 空态/校验失败无邻近反馈，容易被判成“保存按钮坏了”。 | 按 mode 计算 canSave（scan 需 scannedPairing、link 需 parseLink、manual 需 parseManual）并 disabled；输入框下显示校验错误并滚动/聚焦；保存前 guard。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-36** | M-14 | DSH 顶栏/会话管理 | 顶栏 Menu 与 toolbar 同时放“管理实例”和横竖屏切换；会话列表“新建”先关 sheet 再 sleep 400ms 打开新 sheet；重命名空/超 80 字符静默无提示。 | DSHConsoleView.swift:133-147,167-184,715-719；DSHViews.swift:318-324,329-336 | **P2** | 重复控件增负担；固定 sleep 在慢设备可能丢弹窗；非法重命名静默失败。 | 菜单只保留实例切换/添加，管理/旋转交给 toolbar（或反之）；单一 sheet 状态机/onDismiss 串联新建，不用 sleep；重命名按钮旁显示校验错误并 disabled。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-37** | M-15 | Hermes 通知中心 | 无 sessionID 的通知行仍可点但无反应；单条清除 xmark 直接 clear，无确认/撤销。 | HermesNotificationCenter.swift:427-434,457-462 | **P2** | “看起来能点但没反应”削弱信任；误触清除通知无法恢复。 | 无会话目标的行禁用点击/不设按钮形状，或点击展开详情；单条清除提供左滑撤销或确认；保留标记已读。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-38** | M-16 | Hermes 工具时间线 | 失败工具的“重试”实际发送新用户消息“请重试上一步。”，不是确定性重试该工具；会新开一轮/重复副作用。 | HermesMessageViews.swift:385-391；HermesConversationView.swift:97-99；Localizable.xcstrings tool.retry.prompt | **P2** | 用户以为重试同一工具，实际新轮次并可能改变上下文/重复副作用。 | 若协议不支持工具级重试，按钮改名“请智能体重试上一步（发送新消息）”并确认；若支持则调用 tool retry；至少提示实际行为。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-39** | M-17 | Hermes 输入栏重定向 | 运行时 Menu 的 redirect 用 destructive 立即打断当前生成并重定向，无确认；草稿为空时 Menu 被 disabled 但无原因提示。 | HermesComposerView.swift:95-115 | **P2** | 误点成本高（中断长任务/工具）；禁用菜单无解释。 | 重定向前确认/提供撤销提示；空草稿时显示“输入内容后可引导/重定向”说明，或保留菜单并禁用动作带 hint。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-40** | M-18 | Hermes 诊断 | 诊断工具栏两个 icon-only（刷新、wifi=重连）；重连点击后无 ProgressView/disabled/状态反馈，只能靠 accessibilityLabel 区分。 | HermesDiagnosticsView.swift:47-65 | **P2** | 图标语义模糊（wifi 像状态又像重连），无 loading 反馈，易连点或以为没执行。 | 改带文字“重连”按钮或明确图标；点击显示进行中并 disabled；刷新同理；显示最近一次重试结果。 | 修复组 | 待修 | 静态对照 + 构建 + 真机 |
| **N-41** | M-19 | 禁用态无理由 | HermesSessionManagement 置顶/模型在 !hasClient 时 disabled 但页面无连接状态；HermesSessionsView 新建 disabled；DSHServer 模型按钮 sid 空时 disabled 只显示“模型”。 | HermesSessionManagementView.swift:184,193；HermesSessionsView.swift:169；DSHViews.swift:132；对照正确示例 DSHViews.swift:810-820 | **P2** | 用户不知道为什么按钮点不动，容易误判 bug。 | 按钮附近显示“未连接 Hermes/请先新建或选择会话”一行说明；未连接页显示连接 CTA；为 disabled 控件加 accessibilityHint；DSH 模型按钮提示“选择会话后可切换模型”。 | 修复组 | 待修 | 静态对照 + 构建 + 真机（无障碍） |
| **N-42** | M-20 | 文件浏览器路径 | 路径输入为空时“前往/回车”静默无反应；navigate trim 后为空直接 return，无禁用/错误提示。 | SharedViews.swift:414-415,565-570 | **P2** | 用户删空路径点前往没反馈，视为死按钮。 | pathInput 为空/未变化时禁用“前往”及 onSubmit；或行内错误“请输入目录路径”。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |
| **N-43** | M-23 | Hermes 服务器管理 | 重连/断开/清除连接按钮无 disabled/ProgressView；点击只触发异步 Task；reconnect 无错误/状态反馈；可连点重复请求。 | HermesServersView.swift:42-56；HermesWorkspaceModel.swift:289-308 | **P2** | 较慢异步操作无 loading/防连点会重复请求/状态抖动，用户不知道是否点中。 | 统一 busyAction/isReconnecting；执行中禁用+ProgressView；完成/失败显示 inline 结果；断开/清除加确认（与 N-26 一起）。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |

### 3.D D. 易用性 / 引导 / 错误

| 编号 | 原编号(J/A/M) | 模块/页面 | 现象（合并同义项，保留不同证据） | 证据（文件:行号/报告） | 严重度 | 为什么会伤害体验 | 具体改法（融合三师，可执行参数/方案） | 负责人 | 状态 | 复验方式 |
|---|---|---|---|---|---|---|---|---|---|---|
| **N-44** | A-08 | DSH 首屏/空态文案 | 入口/空态大量内部术语：WKWebView、stock、/?frontend=stock、43 位配对码、dsh1/dsh2、CA、/mobile-access/discovery。 | DSHHubView.swift:46-49；DSHConsoleView.swift:253-261,683,688；DSHPreflight.swift:29-39；DSHPairing.swift:191-205 | **P1** | 新用户看不懂“DSH 是什么/为什么这么复杂”，像开发者工具而非产品。 | 首屏只保留“DSH 工作台/远程桌面工作台/扫码配对”人话；技术细节收进“帮助/诊断”；统一术语表（见 altman.md §2.1）；DSH 空态先给 3 步配对说明，不先讲架构。 | 主控 | 待修 | 静态对照 + 本地化 + 构建 + 真机 |
| **N-45** | A-11 | 离线启动 / 登录态 | 有保存 cookie 但网络失败时 bootstrap 直接 authenticated=false 回 LoginView，无 loginError/重试；看起来像被登出。 | AppModel.swift:194-217；RootView.swift:14-15,146-149 | **P1** | 断网时用户被要求重新输入口令，且不知道是网络问题；容易误以为会话丢失。 | 区分“离线但保留会话/网络错误/未登录”；显示网络 banner+重试；保留 cookie 并支持一键重连；登录页展示网络错误而非空表单。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机（断网） |
| **N-46** | A-16 | 错误文案 | 错误可能直接显示服务端 detail/error、String(describing: error)、HTTP 409/429/500、ns.localizedDescription；技术黑话进主提示。 | APIClient.swift:18-21,107-116；DesignSystem.swift:190-208；DSHWebSession.swift:65-98；DSHPreflight.swift:29-39 | **P2** | 用户看到英文/堆栈/状态码不知道下一步；与“原因+动作”要求不符。 | 错误码→稳定人话+动作；原始 detail 折叠到“详情/诊断”；不要用 localizedDescription 做主文案；补错误映射单测。 | 修复组 | 待修 | 单测 + 静态对照 + 构建 + 真机 |

### 3.E E. 本地化 / 文案 / 检查器

| 编号 | 原编号(J/A/M) | 模块/页面 | 现象（合并同义项，保留不同证据） | 证据（文件:行号/报告） | 严重度 | 为什么会伤害体验 | 具体改法（融合三师，可执行参数/方案） | 负责人 | 状态 | 复验方式 |
|---|---|---|---|---|---|---|---|---|---|---|
| **N-47** | A-15 | DSH 本地化 / 检查器 | DSH 控制台/会话/扫码仍有大量硬编码中文；检查器报 hardcoded 0（同名 key 已存在于 catalog，无法识别模块 bundle），切 en 会漏译，门禁假绿。 | DSHConsoleView.swift:208,362,580-582,660,683,713,716,916,939,942,1011-1016,1034；DSHWebSession.swift:61-98；DSHQRScanner.swift:145-158；check_localization 输出 hardcoded=0 | **P2** | 中文用户暂时能看，但未来 en 漏译；门禁“0 硬编码”是假绿，后续回归难发现。 | 全部 DSH 用户文案迁 CoreL10n；检查器按调用模块/要求 CoreL10n 校验，并补测试防止 raw Text/Button/Label 误判；DSH 内部错误/动态提示一并入 catalog。 | 主控 | 待修 | 本地化 + 单测 + 静态对照 + 构建 |
| **N-48** | M-22 | 按钮文案 / 关闭方式 / 本地化 | 关闭弹窗混用“取消/关闭/完成”；删除类混用“删除/清除/断开/清除连接”；DSHAdd/List/QR 等有硬编码中文未走 CoreL10n。 | HermesConnectionSheet.swift:100-104；HermesSettingsView.swift:148-154；DSHConsoleView.swift:459-465,473-486,713-716；DSHViews.swift:326-332,386；SettingsView.swift:108-110 | **P2** | 跨模块按钮文案不统一，用户需猜“取消/关闭/完成”是否等价；破坏性词不统一降低确认清晰度；硬编码破坏本地化体系。 | 统一规范：编辑表单“取消/保存”，管理列表“完成”，只读弹层“关闭”；删除用“删除”、清缓存/凭据用“清除”、连接用“断开/清除连接”；全部走 CoreL10n/Hermes L10n catalog；加 localization checker 门禁。 | 修复组 | 待修 | 本地化 + 静态对照 + 构建 + 真机 |

## 4. 修复优先级

### 4.1 必须修的 P1（按用户影响排序，共 24 项）

1. **N-25** 追问“取消”只改本地不通知服务端 → 当前轮次卡住/另一端再弹。
2. **N-28** 旧对话发送/新建失败仍清空待发图片/文件 → 输入丢失。
3. **N-29** 编辑重发先 rewind 后 send，失败无回滚 → 原消息/分支可能丢。
4. **N-30** 语音/TTS/assistant/会话“重试”与行为不符 → 用户误以为恢复。
5. **N-26** 登出/清连接/断开/清全部通知无二次确认，`try?` 吞错 → 误操作丢凭据/通知。
6. **N-01** 6 Tab + DSH 多入口/跳 Tab/More 折叠 → DSH 入口可能找不到。
7. **N-03** Dot 与 Chat→Hermes 两套会话/状态/同名 → 用户以为记录互通。
8. **N-04** Hermes 无一级入口、默认模型 API、G2 ≥4 步 → 主角隐藏。
9. **N-05** 三套身份，登出不清 DSH/Hermes 凭据 → 隐私/重复配置。
10. **N-27** Hermes 首次令牌无获取路径 + 能力页无“去连接” → 死路。
11. **N-45** 离线启动直接回登录页且无错误 → 误以为被登出。
12. **N-32** Hermes 草稿只存内存，切引擎即丢 → 切换丢输入。
13. **N-06** 设置找不到 Hermes/DSH/主题/通知，DSH 无 gear/bell → 设置入口孤立。
14. **N-07** 首次使用无统一引导/帮助 → 60 秒做不成第一件实事。
15. **N-31** Hermes 记忆是暂不可用假入口 → 浪费路径/显得未完成。
16. **N-02** iOS16 无 DSH 入口/深链静默 → 支持版本功能缺失。
17. **N-08** 设备页不含 DSH 实例、设备失败静默 → G1 看不到在线 DSH。
18. **N-09** DSH 强制 1280px 桌面视口 → 手机竖屏可读性差。
19. **N-44** DSH 首屏/空态技术黑话 → 新用户看不懂。
20. **N-16** DSH 隐私遮罩透出内容 → App Switcher 泄露。
21. **N-13** 三套页面外壳/列表/背景/工具栏 → 三个 App 拼接感。
22. **N-14** 底部输入栏材质分裂/穿栏参数不足 → 可读性/层级不一致。
23. **N-15** textTertiary 对比不足（2.84–3.51:1） → 小字难读。
24. **N-17** DSH 旧 Palette/teal CTA/圆角/内边距不统一 → 旧 App 移植感。

### 4.2 可延后的 P2（共 24 项）

- **A 入口/导航（3）**：N-10 selectedTab 不持久化；N-11 DSH 无实例多一跳；N-12 Hermes 深链 sheet 无关闭/DSH pair 不预检/双 URL 处理。
- **B 视觉（7）**：N-18 DSH 空态 CTA 对比；N-19 Hermes 通知横幅材质/参数；N-20 DSH 顶栏触控/图标/desktopcomputer 重复；N-21 三套空态/错误态；N-22 Hermes 回到底部按钮；N-23 caption2 11pt；N-24 DSH 顶栏 98% 背景/重复实现。
- **C 按钮/状态（11）**：N-33 上传后不刷新；N-34 新建会话防连点；N-35 DSH 添加保存校验/错误不可见；N-36 DSH 顶栏重复管理/400ms sleep/重命名静默；N-37 通知行无反应/清除无撤销；N-38 工具“重试”发新消息；N-39 重定向无确认/禁用无原因；N-40 诊断重连无 loading；N-41 禁用态无理由；N-42 空路径前往无反应；N-43 服务器重连/断开无忙碌态。
- **D 易用性/错误（1）**：N-46 错误文案直出 detail/HTTP 码/`localizedDescription`。
- **E 本地化/文案（2）**：N-47 DSH 硬编码 + 检查器盲区；N-48 按钮文案/关闭方式/删除词不统一。

### 4.3 需跨文件/架构改动的项（修复组注意）

- **5 Tab 收敛 / 入口统一**：N-01（RootView、DSHHubView、ChatView、DSHConsoleView、DSH 引擎选择）、N-02（project.yml、RootView、DSHHubView、DSHInstanceStore、发布说明）、N-03（AppModel+Dot、ChatView、HermesWorkspaceView/Model）。
- **身份/登出统一**：N-05（AppModel、DSHInstanceStore、DSHWebSession、HermesWorkspaceModel/ServerStore/Keychain）；与 N-26（确认）一起改。
- **设置中心**：N-06（SettingsView、HermesSettingsView、DSHInstanceList/DSHConsoleView、DSHSettingsCard、RootView 工具栏）。
- **Hermes 草稿持久化**：N-32（HermesWorkspaceModel 生命周期/持久化、ChatView 引擎切换、AppModel 生命周期）。
- **DSH 最低版本策略**：N-02（product 决策：升 iOS17 或 iOS16 禁用态；同步 release notes/Info/测试）。
- **设计系统/共享组件**：N-13（DesignSystem/HermesTheme/DSHLegacyStyle/各列表）、N-14（共享 ComposerBar：Chat/Dot/Codex/DSHViews/HermesComposer）、N-15/N-17（全局 token）。
- **DSH 本地化检查器盲区**：N-47（DSH 7+ 文件 + `tools/check_localization.py` + `tools/tests`）；修复后必须把 DSH 文案纳入模块感知检查，否则“0 硬编码”仍假绿。
- **DSH 桌面适配**：N-09（需 DSH 上游/产品确认移动适配或自适应视口，涉及 WKWebView prelude/横屏策略）。

## 5. 复验要求

1. **逐项复验**：每行“复验方式”列至少完成所列项；修复者先自验，再由发现者/另一 Worker 复核；复核记录必须带命令输出/行号/截图（真机/模拟器）并在本表状态改“已验证”，未复验不得写“已修复”。
2. **静态对照**：diff 行号与问题证据对应；`swiftc -parse`/`swift package dump-package` 通过。
3. **单测**：`swift test`（NexusHermesKit）、`NexusSelfTest`（macOS）、DSH 逻辑 harness；涉及按钮/协议/状态机的项补 XCTest/harness（N-25/N-28/N-29/N-30/N-32/N-33/N-34/N-38/N-42 等）。
4. **本地化**：`python3 tools/check_localization.py --format json` exit 0；N-47/N-48 还需检查器能按模块识别 raw 文案并补测试，不能只看 hardcoded=0。
5. **安全扫描**：`python3 tools/check_secrets.py --json` errors 0；N-05/N-16 重点检查登出/后台遮罩不留凭据或内容。
6. **构建**：macOS 15 + Xcode 16.4 + XcodeGen 2.49.1，`xcodebuild` 无签名 arm64，`NexusSelfTest`/`swift test`/IPA SHA 记录；当前 Actions 计费阻断，构建未完成。
7. **真机/模拟器**：浅/深色、iPhone SE/Pro Max、横屏、键盘、滚动穿栏、sheet/返回、后台/App Switcher、断网/未配对/已配对；重点覆盖 G1–G5 与 Top 3 真机检查点。
8. **完成定义**：P0=0、P1=0；P2 经评审可延后/已修；所有“已验证”有证据；构建与真机证据齐全后才能宣称 0.8.0 融合完成。

## 6. 原始编号 → 新编号映射概要

- **J（乔布斯）**：J-01→N-01；J-02→N-13；J-03→N-14；J-04→N-15；J-05→N-16；J-06→N-17；J-07→N-18；J-08→N-19；J-09→N-20；J-10→N-21；J-11→N-22；J-12→N-23；J-13→N-24。
- **M（马斯克）**：M-01→N-01；M-02→N-03；M-03→N-06；M-04→N-25；M-05→N-26；M-06→N-31；M-07→N-27；M-08→N-28；M-09→N-29；M-10→N-30；M-11→N-33；M-12→N-34；M-13→N-35；M-14→N-36；M-15→N-37；M-16→N-38；M-17→N-39；M-18→N-40；M-19→N-41；M-20→N-42；M-21→N-02/N-12；M-22→N-48；M-23→N-43。
- **A（奥特曼）**：A-01→N-07；A-02→N-01；A-03→N-04；A-04→N-27；A-05→N-05；A-06→N-01；A-07→N-02；A-08→N-44；A-09→N-09；A-10→N-06；A-11→N-45；A-12→N-32；A-13→N-08；A-14→N-13；A-15→N-47；A-16→N-46；A-17→N-11；A-18→N-10；A-19→N-12；A-20→N-07。

## 7. 备注

- 三份原始报告与本文本一起复制到 `/opt/data/nexus-audit-reports/repo-bundle/`；原报告未删改。
- 本表是修复/复验的唯一问题清单；修复组按 N 编号回填状态与证据，不再引用原始编号做状态追踪（保留“原编号”列追溯）。
- 当前全部为静态审计；Actions 计费阻断导致没有构建/截图/真机。任何“通过”都必须等复验证据，不得以静态推断冒充运行结果。
