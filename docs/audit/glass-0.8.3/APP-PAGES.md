# 0.8.3 视觉复刻 · App 页交付说明（feat/glass-app）

- 分支/基线：`feat/glass-app`，从 `feat/nexus-hermes-dsh-merge` @ `1e0f892` 新建独立 worktree `/opt/data/worktrees/nexus-glass-app`；只本地 commit，不 push。
- 依据：`061-BASELINE.md`（0.6.1(11)/`e4ce311` 精确参数与逐屏映射）、`01-乔布斯-视觉与毛玻璃.md`；foundation `NexusGlass.swift`（574 行，已按 0.6.1 重做）提供 `NexusBackdrop`/`nexusGlass(radius:)`/`accentIndex`/`chatPaper`/`chatFill`/`NexusStatusPill`/`NexusStatusDot`/`NexusGlassEmptyState`/`NexusGlassEntryCard`/`NexusGlassSectionHeader`/`NexusGlassIconBadge`。
- 范围：仅 `ios/NexusCore/Sources/NexusCore/**` 呈现层（17 个文件，含 catalog 新增 5 key）；未碰 `prototype/`、`Models.swift`、`AppArchitecture/AppCoordinator` 逻辑、`NexusHermesKitUI/**`。
- **真玻璃**：`nexusGlass` 在 `#if compiler(>=6.2) && os(iOS)` + `if #available(iOS 26.0,*)` 走 `.glassEffect(.regular, in: RoundedRectangle(..., style:.continuous))`；Xcode 16.4 / Swift 6.1 回落 `.ultraThinMaterial` + 0.75pt `Color.primary.opacity(0.09)` 描边（`NexusGlass.swift:165-192`）。没有 tint / 白色高光 / 渐变折射边 / shadow / 第二层材质。

## 1. 逐页改前 → 改后（文件:行号为改后）

| 页面 | 改前 | 改后（0.6.1 原语与参数） | 玻璃后透的是什么 | 深/浅色判定 |
|---|---|---|---|---|
| 全局 RootView / MainTabs | `Color.nexusBackground` 平灰根底；固定蓝 `.tint`；5 Tab 系统 TabBar | `RootView.swift:197` `NexusBackdrop()` 根底；`:35-36` `.preferredColorScheme(appearance)` + `.tint(NexusBackdrop.tint(accentIndex))`（foundation 已有）；`MainTabs` 保留 5 Tab（`:89-107`）与 `.tag` 逻辑不变；登录卡 `:188` `.nexusGlass(radius:18)` | 根底为 `chatPaper` + 2 个极淡光斑（0.065 主题色 / 0.045 indigo、440/360、14s 漂移），`ignoresSafeArea` 延伸到系统 TabBar 之下；iOS 26 TabBar 自带 Liquid Glass | 浅 `chatPaper #FFFFFF`、深 `#101012`；主题色 7 选联动；系统/浅/深 Picker 生效 |
| 对话页（未连接，用户重点） | 平灰底 + 白色引擎块 + `Divider()`；无状态；未连接时仍显示 Hermes 工作区空列表 | `ChatView.swift:53` `NexusBackdrop()`；去掉 Divider 与实色引擎块；`:68-96` 玻璃胶囊栏 `HStack.frame(minHeight:54).nexusGlass(radius:29).padding(.horizontal,14).padding(.vertical,4)`，承载短标题 `对话` + 一行弱化副文案（`Hermes 助理`/`模型 API`/`Codex`）+ `NexusStatusPill`（`:89`，状态来自 `ConnectionStatus.from(hermes.nexusConnectionSignal).label`，绿/橙/红）；`:37-47` 未连接用 `NexusGlassEmptyState`（44pt 气泡图标、标题「未连接 Hermes 服务器」、一句解释、实色 accent「连接 Hermes」按钮 radius 12）→ `hermes.showConnectionSheet = true`，`:59` 绑定 `HermesConnectionSheet`；引擎切换与连接入口功能保留 | 玻璃胶囊后透的是光斑背景（safeArea 顶栏，无滚动内容穿栏）；空态直接压在光斑上 | 浅/深均用 `NexusTokens.textPrimary/textSecondary` 语义色；accent 按钮前景 `chatPaper`（浅色白底上为 accent 粉/主题色，深色深底上同），状态胶囊 0.14 底语义色分明 |
| 对话页 composer（模型 API） | `ChatView.swift` VStack 内嵌 composer，实色 `.background(Color.nexusBackground)` 条 + `TextField` 白块 + 1pt 描边 | `ChatView.swift:265` `safeAreaInset(edge:.bottom, spacing:0){ composer }`；`:478` 输入胶囊 `.nexusGlass(radius:22).padding(.horizontal,14).padding(.vertical,8)`；发送按钮仍是 `Circle(nexusAccent/nexusDanger)` 实色圆，禁用降透明度；`:260` 未配置 Key 提示 `warning.opacity(0.10)` 实色浅底（非 1pt 语义描边） | 玻璃后透 `NexusBackdrop` 光斑；safeAreaInset 使 composer 浮在内容区之上（0.6.1 `ChatShell.swift:319-332` 同形态） | 浅/深系统材质自适应；文字语义色；无自定低对比灰 |
| DSH 页（用户重点） | 进页 `largeTitle DSH` + 副标题 + 「远程桌面」长说明两段灰字；`ConnectionOverviewBar` 一行小字 `Nexus … · Hermes … · DSH …`；系统表单式白卡入口；`Color.nexusBackground` 底 | `DSHHubView.swift:20` `NexusGlassSectionHeader("DSH", subtitle: 一行)`（title2 bold + footnote）；`:57` 长说明收进 `DisclosureGroup("详情")`；`:26` `ConnectionOverviewBar` 换玻璃卡（`ConnectionOverview.swift:74-90`：主 `NexusStatusDot(8pt)` + `Nexus %@` body semibold 大状态，`NexusStatusPill` 总状态，次行 `Hermes %@`/`DSH %@` 两个 12pt 胶囊，全部 0.14 底，`.nexusGlass(radius:18)`）；`:40,46` 本机 DSH / Mac 工作台改 `NexusGlassEntryCard`（radius 18、minHeight 105、padding 16、accent `.title2` 图标、headline+caption、chevron）；`:90` 实例行 `.nexusGlass(radius:18)`；`:34` 深链提示玻璃 radius 18；`:106` 页底 `NexusBackdrop()`；远程桌面入口 `DSHHomeCard` 保留实例数/当前实例信息并改 `.nexusGlass(radius:18)`（`DSHConsoleView.swift:1054`）；两个原生入口改为 `navigationDestination`（`DSHHubView.swift:129-137`），功能不变 | 玻璃卡/胶囊后透 2 光斑背景（浅色近白、深色近黑的彩色薄雾），非滚动内容 | 状态色：在线绿 `#248A3D/#30D158`、未配置橙 `#B2500E/#FFD60A`、离线/未授权红 `#C9271E/#FF453A`；`nexusGlass` 用 `Color.primary.opacity(0.09)` 描边，浅深均自适配 |
| DSH 控制台 | 自绘顶栏实色 `nexusBackground` + 0.5pt 分隔线；实例菜单白块 + 1pt 描边；空态/管理/添加/编辑页实色底或白卡；隐私遮罩 `nexusBackground` | `DSH/DSHConsoleView.swift:229` 顶栏 `.nexusGlass(radius:29)` + `frame(minHeight:54)` + `padding(.horizontal,14).padding(.vertical,4)`（关闭/实例切换/重加载/旋转仍 44pt、`@ScaledMetric`）；`:184` 内嵌实例菜单改 `Capsule().fill(Color.chatFill)`（0.6.1 引擎胶囊，避免玻璃盖玻璃）；`:260,270,395,463,573,1054` 卡片改 `.nexusGlass(radius:18)`；`:74,293,467,726,973` 页底 `NexusBackdrop()`；WebView 区本身仍不透明；`:63` 隐私遮罩保持实色 `Color.chatPaper`（不改成玻璃） | 顶栏/卡片后透光斑；WebView 区域不透出内容（安全） | 隐私遮罩浅白/深 `#101012` 不透明；玻璃描边随 `Color.primary` 自动反转 |
| 简报 Dot | 平灰底、无视觉锚点、CTA `.borderedProminent` 系统按钮 | `DotView.swift:30` `NexusBackdrop()`；`:16-22` 130pt `NexusGlassIconBadge("sparkles")` 锚点 + 透明行底；`:44` 保留 0.6.1 `Circle 8pt + StatusPill` 状态层次；`:218-231` CTA 改实色 accent radius 12 + `chatPaper` 前景，`buttonStyle(.plain)`；只读简报/记忆/会话记录与「进入 Hermes 对话」功能不变 | 锚点直接压光斑；实色按钮不参与折射 | 浅/深语义色；主题色按钮在两种模式均可见 |
| 任务 | 平灰底；三类标题为系统 Section header（普通 Text + 计数） | `TasksView.swift:72` `NexusBackdrop()`；`:97` 标题改 `NexusGlassSectionHeader(title, style:.compact)`（title3 bold）；`:188` 详情页 `NexusBackdrop()`；`StatusPill` 0.14 与 `EmptyStateView` 保持 0.6.1 形态。**刻意不给每个 cell 加 blur**（技能性能红线） | 光斑透在透明 plain List 之后；无 per-cell 材质 | `scrollContentBackground(.hidden)` + `listStyle(.plain)`；浅/深由 token 决定 |
| 资源（工程 + 设备） | 平灰底；工程 Section 字符串头；设备 DSH 实例分区为普通行 + 纯 `Circle` + 小字 | `AppGuideView.swift:31`（ResourceHubView）`NexusBackdrop()`；`ProjectsView.swift:75` 工程头改 `NexusGlassSectionHeader(.compact)`，`:81,178` 页底 `NexusBackdrop()`；`DevicesView.swift:50-85` DSH 实例分区改 **单张玻璃分组卡** `.nexusGlass(radius:18)`（非逐行 blur），内含 `NexusStatusDot` + `NexusStatusPill(shortLabel)`，header 用 `NexusGlassSectionHeader(.compact)`；`:125` 页底 `NexusBackdrop()`；所有字段/功能保留 | 分组卡后透光斑；设备状态色点/胶囊为实色 | 在线绿 / 离线灰；0.14 状态底；浅深语义色 |
| 设置 | `Color.nexusBackground` 底 + plain List + 系统分组外观 | `SettingsView.swift:189` `NexusBackdrop()`；保留 foundation 已恢复的 0.6.1「个性化」分区（`:26-53` 外观 Picker + 7 色 28pt 主题圆点 + `.tint` 联动）；「智能体与工作台」「连接状态」「帮助与关于」仍在透明 plain List 上（0.6.1 `SettingsView.swift:123-127` 同形态），连接状态区用玻璃 `ConnectionOverviewBar`；toolbar「关闭」保留 | 玻璃状态卡后透光斑；列表行透明 | 主题色圆点即 `NexusBackdrop.colors`；浅/深由 appearance 控制 |
| 引导 AppGuideView | 5 处 `Color.nexusBackground` 平底；欢迎/帮助卡片白块 + 1pt 描边；按钮 `.borderedProminent`/`.bordered` | `AppGuideView.swift:31,69,106,209,289` 全部 `NexusBackdrop()`；`:243` `guideCard` 改 `.nexusGlass(radius:18)`（largeTitle/title2 主次 + 一句说明）；离线/服务错误/开始使用按钮改实色 accent radius 12 + `chatPaper`；快捷动作改 `Capsule().fill(Color.chatFill)`（0.6.1 引擎胶囊）；可跳过、全部本地化 key 保留 | 玻璃卡后透光斑；快捷胶囊为实色 `chatFill` | `chatFill #F6EDF2/#30272D` 浅深分明；accent 按钮前景 `chatPaper` |
| 弹层 / sheet / 横幅 | `UnlockSheet` 用 `Form`（系统表单）；`TargetResolverView` 无背景、会话目标 `.borderedProminent`；`OpsCenterView` 平底 | `SharedViews.swift:45` `Form`→`List` + `:77` `NexusBackdrop()` + plain/hidden；确认解锁改实色 accent；`:305` 会话目标改 `NexusGlassEmptyState`（图标+标题+一句+主按钮），`:325` sheet 内容 `NexusBackdrop()`；`OpsView.swift:49,51` `NexusBackdrop()`。**系统 `.sheet` 材质未强制覆盖**（全仓 `presentationBackground` 0 命中）；隐私遮罩实色保留 | 系统 sheet 材质叠在光斑之上；自定义浮层用 `nexusGlass(radius:18)` | 系统材质随外观；语义色 |

## 2. 一致性（对照技能与基线）

- 圆角体系：玻璃 18（卡/胶囊/分组/横幅）、22（composer）、29（自绘顶栏）；控件 12（accent 按钮）、16（小控件）、Capsule（状态/引擎胶囊）；无 5 种并存的玻璃圆角，无自创渐变边/阴影/tint/高光。
- 材质层级：每屏最多「`NexusBackdrop` 光斑底 + 一层玻璃浮层 + 系统导航栏/sheet」；已排除 CodexView 输入框误转玻璃造成的玻璃盖玻璃（保留 0.6.1 的 `nexusSurface` 文本框 + `separator.opacity(0.6)` 1pt 描边，外层 composer 为 `.ultraThinMaterial`）。
- 字号：正文 `NexusFont.body`（17pt）/ footnote 13pt / caption2 12pt（唯一有意可读性偏离，0.6.1 为 11pt）；标题 `title2/title3 bold` 短且有主次；状态 `NexusStatusPill` 12pt medium。
- 状态色分明、0.14 胶囊底；空态统一「主体图标 + 标题 + 一句解释 + 一个主按钮」；无新增第三方依赖。
- 三个旧 composer（DSHViews:277、CodexView:209、ChatView:800）按 0.6.1 用 `.background(.ultraThinMaterial)` 全宽条，文本框仍是 `nexusSurface` 实色 + 0.6 描边（0.6.1 `DSHViews.swift:213-214,239`）。

## 3. 本地化

`Resources/Localizable.xcstrings` 新增 5 个 manual/zh-Hans key：`未连接 Hermes 服务器`、`连接 Hermes 后即可开始对话，语音与文字消息都会进入当前会话。`、`Nexus %@`、`Hermes %@`、`DSH %@`。当前 Core 904 + UI 925 = **1829**，0 missing / 0 hardcoded / 0 warnings。

## 4. 验证结果（本机 Linux Swift 6.1.2，只读命令）

| 项 | 结果 |
|---|---|
| `swiftc -parse` 改动的 16 个 Swift | 全通过（0 fail） |
| `swift test`（NexusHermesKit） | `189 tests, 7 skipped, 0 failures` |
| `python3 tools/check_localization.py` | exit 0，1829/1829，hardcoded 0，warnings 0 |
| `python3 -m unittest discover -s tools/tests -p 'test_*.py'` | 38 OK |
| `python3 tools/check_secrets.py --root . --json` | errors 0 / warnings 0 |
| `bash tests/hermes-compatibility/run_selftest.sh` | ALL SELFTESTS PASSED（fixtures 44） |
| `swift package dump-package`（NexusCore / NexusHermesKit） | 两包 exit 0 |
| `#if os(iOS)` / macOS 预构建 | 未在 Linux 编译 SwiftUI；改动均为 SwiftUI 呈现且 `swiftc -parse` 通过，iOS/macOS 真编译待 CI（见风险） |

## 5. 遗留 / 风险

1. **未真机 / 未 CI 构建**：iOS 26 `.glassEffect` 分支在 Xcode 16.4（Swift 6.1）下不编译生效，只有 `macos-26` + Xcode 26.2 / iOS 26 运行时能验证「真 Liquid Glass」；当前 CI（`macos-15`/Xcode 16.4）只能给出 `.ultraThinMaterial` 回落版。截图对比与浅/深、横屏、键盘、滚动、App Switcher 门禁均待 CI/真机（见 `061-BASELINE.md` §5 的 `preview-083.sh` 方案）。
2. `ChatRootView` 未连接态用 `HermesWorkspaceModel.shared.hasClient` 判定并显示 `NexusGlassEmptyState`；HermesKitUI worker 同时改 `HermesSessionsView` 的空态，合并后两处不会同时出现（未连接时 NexusCore 拦截），但需真机确认连接后工作区正确接管。
3. 5 Tab 系统 TabBar 未替换为 0.6.1 自定义玻璃 Dock（功能约束：必须保留 5 Tab/DSH 入口）；按基线 §4 的「决策点」记录为**有意偏离**，页面光斑已 `ignoresSafeArea` 延伸到 TabBar 下，iOS 26 系统 TabBar 自带 Liquid Glass。
4. `NexusGlassEmptyState` 的按钮前景固定 `Color.chatPaper`（浅白/深近黑）；0.6.1 `ChatInput` 发送按钮同样用 `chatPaper`，若未来主题色接近白色需复核对比度。
5. 本分支未包含 HermesKitUI 页面（`nexus-glass-hermes` 分支）与 `Models.swift` 任务时间解码修复（`fix/tasks-time-decode` 分支），合并顺序建议：先合两条功能分支，再合 `feat/glass-app`；本分支仅改 NexusCore 页面，冲突面小。

## 6. 交付

- worktree：`/opt/data/worktrees/nexus-glass-app`，分支 `feat/glass-app`，本地 commit（不 push）。
- 逐页清单：本文件（同时置于 worktree `docs/audit/glass-0.8.3/APP-PAGES.md`）。
- 改动摘要：17 个文件，+321/−217 行；39 处平灰底 → `NexusBackdrop`/`.ultraThinMaterial`，17 处实色卡/描边 → 0.6.1 玻璃，新增 5 个本地化 key；未改逻辑/模型/协议。
