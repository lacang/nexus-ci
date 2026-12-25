# 0.8.3 视觉复刻 + 任务页 P0 · 集成修复报告

- 日期：2026-12-25
- 分支/最终基线：`feat/nexus-hermes-dsh-merge`；合并前 `1e0f892`（0.6.1 玻璃基底）→ merge `fix/tasks-time-decode` @ `3926d17`（`f181254`）→ merge `feat/glass-hermes` @ `9241b10`（`7735fc6`）→ merge `feat/glass-app` @ `f38fd25`（`2beb4d5`）→ 版本/文档/集成提交。
- 版本：**0.8.3 (17)**；最低系统 iOS 17.0；App + `NexusHermesWidgets` 同步。
- 范围：0.6.1（`e4ce311`/`38a177c`）视觉语言复刻（NexusBackdrop/nexusGlass/主题色/App 页/Hermes 页）+ 任务页 P0 时间解码修复（服务端统一 epoch ms + iOS 容错解码 + 测试）。**保留 0.8.2 的全部逻辑、本地化 key、5 Tab、DSH 控制台、全双工语音、通知/深链/错误映射。**
- 输入：`061-BASELINE.md`、`APP-PAGES.md`、`HERMES-PAGES.md`（均归档于同目录）；`docs/audit/round2/`。
- 未改 master、未 force、未触发 nexus-ci；未输出凭据。

## 1. 0.6.1 基线对照（复刻结果）

| 0.6.1 基线 | 0.8.3 集成结果 | 证据 |
|---|---|---|
| `NexusBackdrop`：`chatPaper` 实底 + 两枚极淡光斑（主题色 0.065 / indigo 0.045，endRadius 440/360，14s easeInOut 漂移，尊重 reduceMotion） | 重写为 0.6.1 原语：`NexusTokens.chatPaper` + `NexusBackdrop.tint(accentIndex)` 0.065 + indigo 0.045；`@AppStorage("accentIndex")`；`accessibilityReduceMotion` 跳过动画；无 LinearGradient/强光晕/GeometryReader/blur | `NexusDesignTokens/NexusGlass.swift:8-14,81-123` |
| `nexusGlass(radius:)`：iOS 26 `.glassEffect(.regular, in: RoundedRectangle(..., style: .continuous))`；旧 SDK `.ultraThinMaterial` + 0.75pt `Color.primary.opacity(0.09)` 描边 | `#if compiler(>=6.2) && os(iOS)` + `if #available(iOS 26.0, *)` 走 `.glassEffect(.regular, in: RoundedRectangle(...))`；fallback `classicGlass` 完全一致；无 tint/高光/渐变边/shadow/第二层材质 | `NexusGlass.swift:163-192` |
| 7 色主题（粉/靛/蓝/青/橙/紫/primary）+ 外观（系统/浅/深）全局联动 | `NexusBackdrop.colors` 7 色、`NexusAccentStore`（`accentIndex`/`appearance`）；`RootView` `.preferredColorScheme` + `.tint(NexusBackdrop.tint(accentIndex))`；设置页 7 个 28pt 色点 | `NexusGlass.swift:89-94,128-161`；`RootView.swift:34-36`；`SettingsView.swift:26-53` |
| `chatPaper #FFFFFF/#101012`、`chatFill #F6EDF2/#30272D` | 新增 `NexusTokens.chatPaper/chatFill`，`Color.chatPaper/chatFill` 别名；用户气泡/引擎胶囊/DSH 胶囊使用 `chatFill` | `NexusDesignTokens.swift:16-17`；`DesignSystem.swift:28-32` |
| 状态胶囊 0.14 底 + 7/3 padding；错误条 danger 0.10；空态实色 accent 按钮 | `NexusStatusPill`（caption2 12pt medium，0.14 底，无 dot 默认）、`NexusStatusDot`、`NexusGlassEmptyState`（图标+标题+一句+实色 accent 按钮 radius 12）、`NexusGlassEntryCard`、`NexusGlassSectionHeader`、`NexusGlassIconBadge` | `NexusGlass.swift:379-560` |
| 全屏 `plain + scrollContentBackground(.hidden) + NexusBackdrop`；系统导航栏/sheet 提供第二层材质 | App/Hermes 页面统一换 `NexusBackdrop`（39+ 处平灰底）；3 个 `Form` 改 `List` plain + hidden；无 `presentationBackground` 覆盖；**5 Tab 系统 TabBar 保留**（0.6.1 自定义玻璃 Dock 未替换，见 §5 有意偏离） | `APP-PAGES.md` §1、`HERMES-PAGES.md` §1；`ChatView`/`DSHHubView`/`HermesSettings*` |

## 2. 逐页改动 / 玻璃后透内容 / 深浅色判定

### 2.1 App 页（NexusCore）

| 页面 | 主要改动（文件:行号） | 玻璃后透什么 | 深/浅色判定 |
|---|---|---|---|
| Root / MainTabs | `RootView.swift:34-36` 外观/主题色；`:197` `LockView` 背景 `NexusBackdrop`；`MainTabs` 保留 5 Tab（`:88-107`）与 `DSHConsolePresenter` | 页面底为 `chatPaper` + 2 光斑；系统 TabBar 在 iOS 26 自带 Liquid Glass；玻璃底延伸到安全区下 | 浅 `chatPaper #FFFFFF`、深 `#101012`；7 色 tint 联动；`appearance` 0/1/2 生效 |
| 对话页（未连接） | `ChatView.swift:19-64`：去 Divider/实色引擎块；`:68-98` 玻璃胶囊栏（radius 29、minHeight 54、主题色图标、`NexusStatusPill`）；`:33-45` `hermes.hasClient` 为假时 `NexusGlassEmptyState`（「未连接 Hermes 服务器」+ 一句 + 实色「连接 Hermes」→ `showConnectionSheet`） | 未连接空态直接压在光斑上；顶栏玻璃后是光斑（无滚动内容穿栏） | 语义色 `textPrimary/Secondary`；状态胶囊在线绿/未配置橙/离线红 0.14 底 |
| 对话页（已连接/Hermes） | `ChatView.swift:33-34` 保持 `HermesWorkspaceView(defaultServerURL: HermesGatewayURL.derive(...))`；保留 `.sheet` 连接页与 `.task onChatAppear` | 工作区页面内 `NexusBackdrop` + 玻璃顶栏/输入栏 | 与 Hermes 页一致 |
| 模型 API composer | `ChatView.swift:267` `safeAreaInset` 浮起；`:478` 输入胶囊 `.nexusGlass(radius:22)`；发送圆仍实色 accent/danger；未配置 Key 提示 warning 0.10 实底 | 玻璃后透光斑 + 滚动消息 | 系统 Material 自适应，文字语义色 |
| DSH Hub | `DSHHubView.swift:20` `NexusGlassSectionHeader("DSH")`；`:23` `ConnectionOverviewBar` 玻璃状态卡；`:40-51` 本机 DSH / Mac 工作台 `NexusGlassEntryCard`（radius 18、minHeight 105）；`:55-68` 远程桌面标题 + 详情 `DisclosureGroup`；`:66-68` `DSHHomeCard`；`:90` 实例行 `.nexusGlass(radius:18)`；`:106` `NexusBackdrop`；`:123-128` 原生 `navigationDestination`；保留 `prewarm`/深链消费/`addPresented` | 玻璃入口卡/状态卡后透 2 光斑（浅色近白、深色近黑薄雾） | 状态色 0.14 胶囊；描边 `Color.primary.opacity(0.09)` 自动随深/浅反转 |
| DSH 控制台 | `DSH/DSHConsoleView.swift`：顶栏 `.nexusGlass(radius:29)`、minHeight 54、44pt 控件；`:184` 内嵌实例菜单 `Capsule().fill(Color.chatFill)`（避免玻璃盖玻璃）；卡片改 `.nexusGlass(radius:18)`；页面底 `NexusBackdrop`；WebView 区保持不透明；隐私遮罩保持实色 `Color.chatPaper` | 顶栏/卡片后透光斑；WebView 内容不透出；隐私遮罩不透明（安全红线保留） | 浅白/深 `#101012` 遮罩；玻璃描边随 `Color.primary` |
| 简报 Dot | `DotView.swift:16-22` 130pt `NexusGlassIconBadge("sparkles")` 锚点；`:30` `NexusBackdrop`；`:44` 8pt 状态点 + `StatusPill`；`:218-231` 实色 accent CTA radius 12 + `chatPaper` 前景；保留只读简报/记忆/会话记录与「进入 Hermes 对话」 | 头像直接压光斑；实色按钮不折射 | 语义色；主题色按钮在浅/深均可见 |
| 任务 | `TasksView.swift:72` `NexusBackdrop`；`:97` `NexusGlassSectionHeader(.compact)`；`:188` 详情 `NexusBackdrop`；无 per-cell 材质；保留 0.8.3 任务时间容错展示（`nexusOrMissing`/`nexusDuration`） | 光斑透在透明 plain List 后 | `scrollContentBackground(.hidden)`；浅深由 token |
| 资源 · 工程/设备 | `AppGuideView.swift:31` 资源页 `NexusBackdrop`；`ProjectsView.swift:75,81,178` 玻璃分组头 + backdrop；`DevicesView.swift:50-85` DSH 实例单张玻璃分组卡 + `NexusStatusDot/Pill`，`:125` backdrop | 分组卡后透光斑 | 在线绿/离线灰 0.14；语义色 |
| 设置 | `SettingsView.swift:26-53` 恢复 0.6.1 个性化（外观 Picker + 7 色 28pt 圆点）；`:189` `NexusBackdrop`；保留「智能体与工作台 / 连接状态 / 帮助与关于」+ `ConnectionOverviewBar` | 玻璃状态卡后透光斑；列表行透明 | 主题色圆点即 `NexusBackdrop.colors`；appearance 生效 |
| 引导/帮助 | `AppGuideView.swift:31,69,106,209,289` `NexusBackdrop`；`:243` `guideCard` → `.nexusGlass(radius:18)`；实色 accent 按钮 radius 12；快捷动作 `Capsule().fill(Color.chatFill)`；保留可跳过/本地化 | 玻璃卡后透光斑 | `chatFill #F6EDF2/#30272D` 浅深分明 |
| 弹层/解锁/通知 | `SharedViews.swift:45` `Form`→`List` + `:77` `NexusBackdrop`；`:305` 会话目标 `NexusGlassEmptyState`；`:325` sheet 内容 backdrop；`OpsView.swift:49,51` backdrop；系统 sheet 材质未覆盖 | 系统 sheet 材质叠在光斑上；自定义空态直接压光斑 | 系统材质随外观 |

### 2.2 Hermes 页（NexusHermesKitUI）

| 页面/组件 | 改动（文件:行号） | 玻璃后透内容 | 深浅色 |
|---|---|---|---|
| 会话列表 | `HermesSessionsView.swift:110` backdrop；`:206` header glass 29；`:239` 搜索 glass 18；`:411` 会话行 glass 18；`:316` 服务器胶囊 `chatFill`；`:268-294` `HermesEmptyState` | 列表滚动内容穿在顶栏/卡片下 | 动态 primary/secondary；chatPaper/chatFill |
| 对话页 | `HermesConversationView.swift:197` backdrop；`:217-247` 自定义 `conversationHeader` glass 29（隐藏系统导航栏，保留返回/电话 44pt）；`:188` 回到底部 glass 22；`:176` composer 仍 `safeAreaInset` 穿栏；空态 `HermesEmptyState` + 条件「去连接」 | 消息流直接压光斑；顶栏/输入栏下有真实滚动内容 | chatFill 用户气泡；系统 Material |
| 输入区 | `HermesComposerView.swift:183` 输入胶囊 glass 22、`:335` 工具条 glass 16；TextEditor 透明；发送 34×34 实色 accent 圆；保留自动朗读/通话/权限/附件；去 `regularMaterial`/0.30 tint/0.5pt 线 | 输入胶囊后是消息流/光斑 | 单层 Material；`chatPaper` 发送图标 |
| 消息/附件/交互 | `HermesMessageViews.swift:56-59` 用户气泡 `chatFill` radius16 无描边；`:330` 工具时间线 glass 16；`HermesAttachmentViews.swift:114` 附件条 glass 16；`HermesInteractionViews.swift:130,295,350,459` 审批/追问/问题/编辑 glass 18/16；选项选中 0.14 状态 tint | 卡片后消息流/光斑 | 状态色 0.14 + 1pt 边；代码块/占位保持必要实色 |
| Markdown | `HermesMarkdownText.swift:203` 表格 glass 16；代码块保持 `codeBackground`、边线 separator 0.6 | 表格透光斑；代码块实色保证对比 | 动态 codeBackground |
| 通知中心/横幅 | `HermesNotificationCenter.swift:240` 横幅 glass 18（去 0.35 描边/0.12 阴影）；`:393` backdrop；`:390-394` plain+hidden；`:365` `HermesEmptyState` | 横幅浮在通知列表/光斑上 | 系统 Material；状态色 |
| 通话/诊断 | `VoiceCallView.swift:24` backdrop；`:105` header glass 29；`:138` 气泡 glass 18；`:211,229` 静音/挂断 62×62 glass 31；`HermesDiagnosticsView.swift:39` backdrop、`:103,119` 信息卡 glass 18 | 通话文字/气泡/控件透出光斑 | 图标语义 accent/danger |
| 设置根/子页 | `HermesSettingsView.swift:142-144` plain+hidden+backdrop；3 个 `Form` 改 `List` plain；子页卡片 glass 18/16（Plugins/ConfigEnv/Skills/MCP/Model/Automations/Servers 等）；根设置不逐行加玻璃 | 卡片后光斑/列表内容；表单输入保留系统控件 | 动态 token；系统 Material |
| 主题/状态组件 | `HermesTheme.swift` `HermesPalette` 别名至 `NexusTokens`；`HermesEmptyState` 42pt accent 图标 + title3 + 实色 accent 按钮；`HermesErrorBanner` danger 0.10；`HermesConnectionBanner.swift:56` glass 18；服务器胶囊 `chatFill` | 空态直接压光斑；状态条浮在内容上 | 状态色 0.14；浅深动态 |

## 3. 任务页 P0：时间解码修复

| 层 | 改动（文件:行号） | 验收 |
|---|---|---|
| 服务端统一毫秒 | `prototype/projects_tasks_api.py:50` `_now_ms`；`:219-253` `_iso_to_epoch_ms`（ISO/带时区/小数秒/空格分隔容错）；`:255-300` `_to_epoch_ms`（数字秒→ms、毫秒保持、字符串数字/ISO）；`:388` 事件 ts；`:426-600` `_normalize_task` 输出 `started_at/updated_at/finished_at` 全为 int ms 或 null；`:506` detail 事件/时间线归一；`:980-984` `/api/tasks/v2` 路由 | `python3 -m unittest discover -s prototype/tests -p 'test_*tasks*.py'`：**17 tests OK**（含 `test_to_epoch_ms_variants`、`test_normalize_task_iso_strings_and_actions_to_ms`、`test_normalize_task_missing_and_invalid_times`、`test_tasks_v2_response_has_only_int_or_null_times`、`test_detail_events_and_timeline_times_are_ms`） |
| iOS 容错解码 | `ios/NexusCore/Sources/NexusCore/NexusFlexibleTime.swift:1-148`（秒/毫秒/数字字符串/ISO/非法→nil，`safeLimit`，`KeyedDecodingContainer.nexusDecodeMillis` `:117-126`）；`Models.swift:629,696-698,730,747,770` 应用到 `TaskV2`、`TasksV2Response`、`TaskV2Event`、`TaskV2Detail`、timeline；`:683` 缺失字段 nil；`:725-728` 非对象条目过滤不整页失败 | `NexusSelfTest/main.swift:178-202` 任务时间容错断言（ISO/毫秒/秒/数字字符串/缺失/null/非法、Response 三类保留、Detail 事件/时间线、`NexusFlexibleTime`、格式化） |
| 回归测试 | `prototype/tests/test_projects_tasks_api.py` 新增 137 行/5 类时间测试；`NexusSelfTest` 新增任务块 | 服务端 17 tests OK；`swift test` 189/7 skipped 保持；任务 P0 不再因单个时间戳让任务页整页失败 |

## 4. 本地化 / 测试（本机真实结果，2026-12-25 Linux Swift 6.1.2）

- `swift test`（NexusHermesKit）：**189 tests / 7 skipped / 0 failures**。
- 任务 API 测试：`python3 -m unittest discover -s prototype/tests -p 'test_*tasks*.py'`：**17 tests OK**。
- 本地化：`python3 tools/check_localization.py`：**exit 0；1829/1829（UI 925 + Core 904）；missing 0；hardcoded 0；warnings 0**。
- `tools/tests`：**38 tests OK**；`check_secrets.py`：**errors 0 / warnings 0**；fixtures：**44 tests ALL SELFTESTS PASSED**；DSH harness：**35/35**；`swiftc -parse` 全部改动 Swift 通过；`swift package dump-package` 两包 exit 0；`project.yml` YAML / 两个 `xcstrings` JSON 合法。
- **未运行**：`NexusSelfTest`（需 macOS/Xcode）、nexus-ci 0.8.3(17) 新构建、真机/模拟器/截图；`deviceVerified=false`。

## 5. 合并与冲突

- 三次 `--no-ff` 合并均无文本冲突：`f181254`（tasks）→ `7735fc6`（glass-hermes）→ `2beb4d5`（glass-app）。
- 手工清理：`DSHHubView.swift` 重复的 `import NexusDesignTokens`（两分支均加）；`NexusGlass.swift` 基线已由 `1e0f892` 提供，无需重复合并。
- 本地化：foundation Core 899 + UI 925 = 1824 → glass-app 新增 5 key（`未连接 Hermes 服务器`、`连接 Hermes 后即可开始对话，语音与文字消息都会进入当前会话。`、`Nexus %@`、`Hermes %@`、`DSH %@`）→ **Core 904 + UI 925 = 1829**，无丢 key。
- 版本：`project.yml` 四处、`AppModel.appVersion/appBuild`、`NexusSelfTest` 断言、`build-unsigned-ipa.sh`、workflow 默认/校验统一 **0.8.3(17)**。
- 文档：`docs/audit/glass-0.8.3/{061-BASELINE,APP-PAGES,HERMES-PAGES,FIX-REPORT-GLASS}.md`；`docs/RELEASE-NOTES-0.8.3.md`；`docs/merge/NEXUS-MERGE-REPORT.md` §13；`docs/audit/round2/FIX-REPORT-R2.md` 任务 P0 记录。

## 6. 限制与遗留（给构建/截图 worker）

1. **真实 Liquid Glass 未编译/未真机**：Xcode 16.4（Swift 6.1）`#if compiler(>=6.2)` 为假，只走 `.ultraThinMaterial` + 0.75pt 描边；`glassEffect` 分支需 Xcode 26.2/iOS 26 SDK 与 macOS-26 runner 验证。当前 CI（macos-15/Xcode 16.4）只能产出回落版。
2. **截图/真机 0 项**：浅/深色、横屏、键盘、滚动、App Switcher、DSH 控制台、VoiceCall、引导、设置主题色、5 Tab 均待真机/模拟器截图（`062-CI-SCREENSHOT-FEASIBILITY.md` 给出 preview-083 方案；本报告不伪称通过）。
3. **有意偏离**：底部导航保留 5 Tab 系统 TabBar（未替换 0.6.1 自定义 4 项玻璃 Dock）；composer 工具条合并为一枚 radius16 玻璃胶囊（未拆 plus+mic 独立布局）；`caption2` 保持 12pt（0.6.1 为 11pt，可读性修复保留）；`textTertiary` 保持 0.8.1 提对比值。
4. **0.8.2 真机门禁仍开放**：AEC/打断/音频生命周期、DSH SE 内存/进程杀、TTS 首句 <500ms 等设备项未验；0.8.3 新增玻璃视觉也未验。
5. **未构建**：0.8.3(17) 尚无新 IPA/artifact/verification；需 nexus-ci 构建 worker 验证 macOS 预构建（NexusGlass `@AppStorage`/`glassEffect` 条件编译、App/Hermes SwiftUI 大改、Core 904/UI 925 catalog、`NexusFlexibleTime`/`Models` 解码、NexusSelfTest 新增任务断言+版本断言）。
6. **P2 遗留**：`NexusGlassPage`/部分兼容 API 未全部被页面使用（保留源码兼容）；`DSHConsoleView` 1280 视口/管理/错误态沿用 0.8.2 方案；OAuth/PKCE、三状态源重构、传输栈统一仍是结构性后续。
