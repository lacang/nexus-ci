# 三师会审 · 乔布斯：视觉与全局毛玻璃审计

- 审计对象：`lacang/nexus` 分支 `feat/nexus-hermes-dsh-merge`，工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`，HEAD `3c9ae17`。
- 范围：原 App（NexusCore 既有页面）、Hermes 板块（NexusHermesKitUI）、DSH 板块（DSHHubView/DSHConsoleView/DSHLegacyStyle）、导航壳、设置、弹窗/sheet、毛玻璃/材质、颜色/字体/间距/图标/空态错误态。
- 审计方式：只读静态源码审计 + 对比度数值计算。**构建/截图边界**：GitHub Actions 仍被计费阻断（先前 guard 失败），本次没有可运行的 Xcode 构建、模拟器、真机或截图；凡涉及浅色/深色实际观感、横屏、键盘、滚动穿栏、弹窗/转场、帧率的结论均标为「静态判定/待构建与真机验证」，不伪造截图或运行结果。
- 只读声明：未修改工作树任何文件，未提交、未推送、未触碰其他 worktree/生产。

## 一、核心判断（3–5 句）

1. 功能骨架已经融合，但**视觉上仍是三个产品拼在一起**：原 App 是 `plain List + 平背景`，Hermes 板块是多处默认 grouped `List`，DSH 控制台还保留旧 `Palette` 渐变背景/旧圆角/旧表单，DSH Hub 又是另一套基线卡片。
2. 导航壳有一个硬伤：基线 5 Tab 新增 DSH 后变成 **6 个 `.tabItem`**，iPhone 的 Tab Bar 最多直接展示 5 项，DSH 入口会被系统收进 More/次级列表，和「明确 DSH 入口」的目标相反。
3. 毛玻璃不是统一层级语言：5 个底部输入栏用了 2 种材质；其中 3 个是 sibling 布局、背后没有内容穿栏，毛玻璃只是装饰性 GPU 模糊；真正盖在滚动内容上的 2 个又缺少顶部细线/底色 tint。
4. 可读性有硬伤：全局 `textTertiary` 在浅色背景上约 **2.92:1**、深色背景约 **3.51:1**（深色 surface 上约 **2.84:1**），却用于 placeholder、时间戳、副标题等 11–13pt 小字；`caption2` 本身是 11pt，低于技能要求的 12pt 辅文下限。
5. 隐私遮罩用整屏 `.ultraThinMaterial`，在 App Switcher 快照里仍可能透出 DSH 页面内容；这是「玻璃不能当装饰/遮罩必须遮挡」的违背，优先级高于普通视觉打磨。

## 二、Top 3 必须改项

1. **先修导航：5 Tab 约束（J-01）**。不要在 SwiftUI 旧式 `TabView` 里放 6 个 `.tabItem`。把 DSH 做成现有 5 Tab 内的清晰中心/入口（例如在「设备」或 Dot 页放 DSH 中心卡片 + 导航栏入口，或合并低频 Tab 后给 DSH 独立 Tab），并真机确认首屏直接可见。
2. **统一设计系统（J-02 / J-06）**。以基线 `DesignSystem` 为唯一来源：settings/通知/列表统一 `plain List + Color.nexusBackground`（或统一 grouped，但只能选一种）；DSH 控制台移除旧 `Palette`、渐变 `NexusBackground`、18/14/10 旧圆角与 teal 主 CTA，改用 `Color.nexusAccent`、12/16 圆角、12/16 内边距；空态/错误态统一到共享组件。
3. **玻璃与可读性一次性校正（J-03 / J-04 / J-05 / J-08）**。真正浮在滚动内容上的底部栏统一 `.regularMaterial` + 顶部 0.5pt 分隔线 + 25–35% 背景 tint；sibling 布局的输入栏若没有内容穿栏，改纯色并删除材质；隐私遮罩改不透明/`.regularMaterial` + 70% 背景 scrim；通知横幅改 `.regularMaterial`、radius 16、shadow 0.12/18/6；`textTertiary` 浅/深至少提升到 secondary（`#6C6C70` / `#98989F`），`caption2` 提升到 12pt。

## 三、技能清单逐项打勾结果

### 3.1 全局毛玻璃专项

- [x] **1. 材质清单**：已全项目搜索 `.ultraThinMaterial` / `.thinMaterial` / `.regularMaterial` / `.thickMaterial` / `.bar` / `.blur(radius:)` / `UIVisualEffectView` / `.background(.clear)` / 自定义渐变与透明蒙层；完整清单见 §四。结果：`.ultraThinMaterial` 6 处、`.thinMaterial` 1 处、`.regularMaterial` 0、`.thickMaterial` 0、`.bar` 0、`.blur(radius:)` 0、`UIVisualEffectView` 0、`.background(.clear)` 0；自定义渐变 1 处、自定义半透明条/蒙层若干。**静态完成，运行态观感待验证。**
- [ ] **2. 叠层规则**：不合格。
  - 同屏玻璃层数：静态未发现 >2 层（Hermes/Dot：系统导航栏 + 底部 composer；DSH 隐私遮罩仅 1 层）；无列表 cell 内 blur。
  - 浮层边界：通知横幅是 opaque surface + 1px warning 描边，无材质；DSH 顶部栏是 98% 实色 + 0.5pt 线（见 J-08/J-13）。
  - 滚动穿栏：Dot（`DotView.swift:45`）和 Hermes（`HermesConversationView.swift:154-156`）的 composer 在 `.safeAreaInset` 上、内容可穿栏，但只用 `.ultraThinMaterial`/`.thinMaterial`，无 tint/顶部细线；按技能「滚动内容从玻璃栏下方穿过」建议至少 `.regularMaterial` 或叠 30–50% 底色，**不合格（J-03）**。
- [ ] **3. 参数合格线**：部分不合格。
  - 系统导航/标签栏由系统 bar material 提供；DSH 自绘顶部栏用 `p.bg.opacity(0.98)` + 0.5pt 线，不是 `.bar`/`.ultraThinMaterial`，属接近不透明硬切（J-13）。
  - 弹层/卡片浮层：通知横幅 radius 12、shadow black 0.12/radius 8/y 2，低于「radius ≥16、shadow radius 16–24、y 4–8」；且未用 `.regularMaterial`/`.thickMaterial`（J-08）。
  - 遮罩：DSH 隐私遮罩只有 `.ultraThinMaterial` 一层，形式上符合「或 ultraThinMaterial 之一」，但用途是隐私遮挡而非可读内容叠加，透出内容会泄露；应按隐私要求不透明或 regular + scrim（J-05）。
  - 文字压在玻璃上：Hermes/老 App 用自定 token 的 `textTertiary` 小字，浅色对比不足（J-04）。
- [ ] **4. 状态回归**：**未验证（无构建/截图）**。静态风险：浅色下 DSH 空态 CTA 黑字对比 3.55:1（J-07）；浅/深 tertiary 小字低对比（J-04）；DSH Hub 平背景 vs 控制台渐变背景在 fullScreenCover/push 转场可能亮度跳变；横屏 DSH 顶栏触控目标 32–36pt（J-09）；键盘/长内容穿栏/Dot/Hermes composer 材质未实测；sheet 来回切换会看到 grouped 与 plain 列表差异（J-02）。全部需真机或模拟器截图复核。
- [x] **5. 性能红线**：静态合格（无同屏 >2 玻璃层、无 `blur(radius:)`、无 cell blur、无 `UIVisualEffectView`、无半径 >30 动态模糊）。但 3 个 sibling 输入栏的 `.ultraThinMaterial` 背后没有内容穿栏，是纯装饰性模糊，属无意义 GPU 开销，按 P2 记录（J-03 改法）。

### 3.2 其余视觉维度

- [ ] **字号层级**：不合格。正文/标题层级基本 ≤4 级（`largeTitle/title2/headline/body/footnote/caption/caption2`）；但 `caption2 = Font.caption2`（`DesignSystem.swift:144`、`HermesTheme.swift:92`）为 11pt，低于辅文 ≥12pt；被大量用于状态 badge、时间戳、通知行、DSH 实例状态（`DSHHubView.swift:66`、`DSHConsoleView.swift:330/514/527`、`HermesComposerView.swift:51/56/155`、`HermesNotificationCenter.swift:348/359`、`DesignSystem.swift:411/421`）。见 J-12。
- [ ] **间距 8pt 网格**：不合格。DSH 控制台继续沿用旧值：`padding(14)`、`radius 18`、`radius 10`、`top 20`、`spacing 6/7/10/14`（`DSHLegacyStyle.swift:44-47`、`DSHConsoleView.swift:161/190/243/250/382/436/562/985/1002-1003`）；DSH Hub 用 `NexusSpace.md`/`NexusRadius.md`（12/12，`DSHHubView.swift:76/112-113`）。同一 DSH 板块内卡片半径 10/12/14/16/18 五种，超出 8pt 体系。见 J-06。
- [ ] **卡片内边距**：不合格。DSH `.nexusCard` padding 14、实例卡 padding 12、DSHHomeCard padding 14、Hub 卡 padding 12（`DSHLegacyStyle.swift:45`、`DSHConsoleView.swift:561/1001`、`DSHHubView.swift:76/112`）；原 App 卡片多为 12/16（`NexusSpace.md/lg`）。同一列表两套内边距。见 J-06。
- [x] **分割线**：静态基本合格。原 App 列表使用系统分隔线并隐藏滚动背景（如 `SettingsView.swift:104-106`）；DSH 卡片/顶部栏用 1pt / 0.5pt 自定义线（`DSHConsoleView.swift:192/222`、`DSHLegacyStyle.swift:47`），局部 0.5pt 与 1pt 不统一但影响低；无「该删未删/该有未有」的明确阻断项。
- [ ] **图标**：不合格（局部）。同栏权重不统一：DSH 顶栏关闭用 `.subheadline.weight(.semibold)`（`DSHConsoleView.swift:127-128`），后退/刷新/旋转/管理为默认 `.body`（`DSHConsoleView.swift:169/174/178/182`、`186` 的 `.font(.body)`），实例菜单 chevron 是 `.system(size:10, weight:.semibold)`（`155-156`）；实例卡 ellipsis 又是 `.subheadline.weight(.semibold)`（`554-555`）。语义重复：DSH Hub 的「DSH Mac（原生）」与 DSH 桌面控制台卡都用 `desktopcomputer`（`DSHHubView.swift:38`、`DSHConsoleView.swift:981`），原生 Mac 与 WebView 桌面版无法靠图形区分。见 J-09。
- [ ] **颜色**：不合格。强调色不唯一：App/Hermes accent 是蓝色 `#007AFF/#0A84FF`（`DesignSystem.swift:63`、`HermesTheme.swift:22`），DSH 控制台把 `Palette.accent` 映射成 `nexusAgentDsh` 青色（`DSHLegacyStyle.swift:16`）并用于主按钮/添加链接/选中态（`DSHConsoleView.swift:266-275/431-437/562-563`、`DSHHubView.swift:96`）。另外 `nexusTextTertiary` 对比不足（J-04）、DSH CTA 黑字在浅色青底上 3.55:1（J-07）。
- [ ] **空态/错误态**：不合格。三套空态：原 App `EmptyStateView` 在 iOS 17+ 走系统 `ContentUnavailableView`（`DesignSystem.swift:232-238`）；Hermes 自绘 `HermesEmptyState`（`HermesTheme.swift:199-223`）；DSH 控制台自绘 56pt 图标 hero（`DSHConsoleView.swift:236-286`）。错误态：原 App/Hermes 用 `ErrorBanner`/`HermesErrorBanner`（`DesignSystem.swift:190-208`、`HermesTheme.swift:133-162`）；DSH 实例/添加/编辑页错误直接是 `.caption` 红字（`DSHConsoleView.swift:279-281/441-443/702-704`），DSH 加载错误又是大卡片（`DSHConsoleView.swift:336-386`）。见 J-10。
- [ ] **融合观感**：不合格（P1）。原 App、Hermes、DSH 三块在列表样式、页面背景、卡片半径、强调色、空态/错误态上至少三套语言；DSH 控制台未完成基线化，是「两个 App 拼在一起」的最明显来源。见 J-02、J-06、J-10。

## 四、全项目毛玻璃 / 材质 / 自定义透明层清单

搜索范围：`ios/App`、`ios/NexusCore/Sources/NexusCore`、`ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI`、`ios/Widgets`（排除 `.build`）。  
计数：`.ultraThinMaterial` 6；`.thinMaterial` 1；`.regularMaterial` 0；`.thickMaterial` 0；`.bar` 0；`.blur(radius:)` 0；`UIVisualEffectView` 0；`.background(.clear)` 0。自定义渐变 1；自定义半透明底/浮层 8（下表 8–16）。

| # | 文件:行号 | 用途 | 当前参数 | 判定 | 具体改法/参数 |
|---|---|---|---|---|---|
| 1 | `ios/NexusCore/Sources/NexusCore/ChatView.swift:461` | `ModelChatView` 底部 composer | `.ultraThinMaterial`；无 tint/描边；composer 是 `VStack` sibling（`ChatView.swift:223-245`），背后无内容穿栏 | **不合格（P2，J-03）** | 若无穿栏：移除材质改 `Color.nexusBackground`/surface 实色；若要保留玻璃：改为 `.safeAreaInset(edge:.bottom)` + `.regularMaterial` + 顶部 0.5pt `Color.nexusSeparator.opacity(0.6)` + `Color.nexusBackground.opacity(0.3)` |
| 2 | `ChatView.swift:780` | `HermesChatView` 旧回退 composer | `.ultraThinMaterial`；sibling（`ChatView.swift:627-637`） | **不合格（P2，J-03）** | 同上；旧回退与新版共用同一 composer 组件，避免两套 |
| 3 | `DotView.swift:278`（容器 `.safeAreaInset` 见 `:45`） | Dot 底部 composer，**真实穿栏** | `.ultraThinMaterial`；无 tint/顶部 hairline | **不合格（P1，J-03）** | `.regularMaterial` + 顶部 0.5pt `Color.nexusSeparator.opacity(0.6)` + `Color.nexusBackground.opacity(0.25–0.35)`；确保最高亮度内容上文字仍 ≥4.5:1 |
| 4 | `CodexView.swift:208` | Codex composer | `.ultraThinMaterial`；sibling（`CodexView.swift:25-26`） | **不合格（P2，J-03）** | 同 #1：无穿栏改实色；要玻璃则统一 safeAreaInset + regular + hairline + tint |
| 5 | `ios/NexusCore/Sources/NexusCore/DSHViews.swift:239` | DSH Server 原生 composer | `.ultraThinMaterial`；sibling（`DSHViews.swift:145-170`） | **不合格（P2，J-03）** | 同 #1；DSH Server/Mac 与 Hermes/原 App 使用同一底部栏 token |
| 6 | `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Conversation/HermesComposerView.swift:168`（容器 safeAreaInset 见 `HermesConversationView.swift:154-156`） | Hermes composer，**真实穿栏** | `.thinMaterial`；无 tint/顶部 hairline；与 4 处 `.ultraThinMaterial` 不同级 | **不合格（P1，J-03）** | 统一为 `.regularMaterial` + 顶部 0.5pt 分隔线 + 25–35% 背景 tint；或全 App 统一 `.ultraThinMaterial + hairline + 35% tint`，不能一处 thin、四处 ultraThin |
| 7 | `ios/NexusCore/Sources/NexusCore/DSH/DSHConsoleView.swift:64` | DSH 后台/切换器隐私遮罩，整屏 | `Rectangle().fill(.ultraThinMaterial)`；无底色 scrim；`scenePhase != .active` | **不合格（P1，J-05）** | 隐私遮罩不能透出内容：改 `Color.nexusBackground`（实色）或 `.regularMaterial` + `.background(Color.nexusBackground.opacity(0.7))`；保留锁图标/文案；真机确认 App Switcher 快照不可读 |
| 8 | `DSHConsoleView.swift:190-193` | DSH 控制台主顶栏 | `p.bg.opacity(0.98)` + 底部 0.5pt `p.border`；无材质；顶栏在 VStack 中，WebView 不穿栏 | **不合格（P2，J-13）** | 无穿栏时直接用不透明 `Color.nexusBackground`（避免 0.98 的 2% 透色/色差）；若要浮层感：`.regularMaterial` + `Color.nexusBackground.opacity(0.35)` + 0.5pt hairline；不要 98% 实色 |
| 9 | `DSHConsoleView.swift:220-223` | DSH 空态顶栏 | 同 #8：0.98 bg + 0.5pt 线 | **不合格（P2，J-13）** | 同 #8；两条顶栏抽共享 view |
| 10 | `DSHConsoleView.swift:326` | DSH 加载全屏覆盖 | `p.bg.opacity(0.96)`；无材质；仅 loading 状态 | **合格（状态层，静态）** | 保持不透明状态遮罩；不要加 blur；深/浅色需真机确认 p.bg 与 WebView 背景无跳变 |
| 11 | `DSHConsoleView.swift:344` | DSH 加载失败全屏覆盖 | `p.bg.opacity(0.97)`；中心卡片 `p.card` + radius 18 + 1pt border（`:382-383`），无阴影/材质 | **合格（静态，错误全屏层）** | 全屏层本身不透明足够；中心卡片若需要浮层感可加 `shadow(.black.opacity(0.10), radius:18, y:6)`，但优先状态内容可读 |
| 12 | `ios/NexusCore/Sources/NexusCore/DSHLegacyStyle.swift:36-39` | DSH 旧渐变背景 `NexusBackground` | `[Color.nexusBackground, Color.nexusGroupedFill.opacity(dark 0.35/light 0.6)]`，全屏忽略安全区 | **不合格（P1，J-02/J-06）** | 删除渐变，统一 `Color.nexusBackground`；若必须保留渐变，改为 `background → background` 2–3% 差且全 App 统一（不建议） |
| 13 | `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Notifications/HermesNotificationCenter.swift:239-241` | 顶部 in-app 通知横幅（浮层） | opaque `HermesPalette.surface`，radius 12，1pt warning 0.4 描边，shadow black 0.12/radius 8/y 2；非材质 | **不合格（P2，J-08）** | `.regularMaterial`（或 `.thickMaterial`）+ radius 16 + 1pt `warning.opacity(0.35)` 描边 + shadow `black.opacity(0.12), radius: 18, y: 6`；与下方卡片边界保持亮度差/描边 |
| 14 | `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Conversation/HermesConversationView.swift:165` | 右下「回到底部」浮动按钮 | `Circle().fill(HermesPalette.surface)`；无描边/阴影/材质 | **不合格（P2，J-11）** | 加 `overlay(Circle().stroke(HermesPalette.separator.opacity(0.6), lineWidth: 1))` + `shadow(.black.opacity(0.12), radius: 8, y: 2)`；或 `.background(.regularMaterial, in: Circle())`，避免叠在白色气泡上消失 |
| 15 | `ios/NexusCore/Sources/NexusCore/DSH/DSHQRScanner.swift:36` | 扫码页关闭按钮底 | `Circle().fill(Color.black.opacity(0.55))`；压在相机预览 | **合格（静态）** | 0.55 黑底 + 白色图标可达标；真机验证亮/暗预览下对比 |
| 16 | `DSHConsoleView.swift:300` | WebView 底层背景 | `Color(uiColor: .systemBackground)`；不透明 WebView 底 | **合格（静态）** | 与 `NexusBackground` 并存时无穿帮；真机确认页面加载前不闪色 |
| 17 | `ios/NexusCore/Sources/NexusCore/CodexView.swift:120` | Codex legend/header 条 | `Color.nexusSurface.opacity(0.6)`；无 blur；叠在平背景上 | **合格（静态，低风险）** | 无穿栏，0.6 透出背景可能产生轻微色差；建议改 `Color.nexusSurface` 实色或 `.bar`，与全局卡片一致（可随 J-03 一并处理，不单列 P） |

> 注：`DSHLegacyStyle` 的 `nexusCard` 与各处 `accent.opacity(0.10–0.14)` 是卡片/状态染色（非玻璃），未计入上表；`DSHConsoleView` 的 `p.bg.opacity(0.96/0.97)` 已列。`UIVisualEffectView`、`.blur(radius:)`、`.background(.clear)` 全项目命中 0。

## 五、统一问题表

| 编号 | 模块/页面 | 现象 | 证据(文件:行号) | 严重度 | 为什么会伤害体验 | 具体改法/参数 | 状态 |
|---|---|---|---|---|---|---|---|
| J-01 | 导航壳 / MainTabs | 6 个 `.tabItem`（Dot/对话/任务/工程/设备/DSH）；iPhone Tab Bar 最多直接显示 5 项，第 6 项会被系统收进 More/次级列表，DSH 入口不直接可见 | `ios/NexusCore/Sources/NexusCore/RootView.swift:47-69`（`.tabItem` 6 处） | **P1** | 「明确 DSH 入口」落空；用户以为没有 DSH；More Tab 又是另一套列表视觉 | 改为 5 Tab：把 DSH 入口放到现有中心页（如「设备」/Dot 的 DSH 中心卡片 + 导航栏按钮），或合并低频 Tab 腾出 DSH Tab；禁止 6 个旧式 `.tabItem`；真机确认首屏 5 项可见 | 待修 |
| J-02 | Hermes 设置/通知/多页 vs 原 App vs DSH 实例/添加/编辑 | 三套列表/页面背景：Hermes 用默认 grouped `List`（无 `.listStyle/.background`）；原 App/DSH Server 用 `.plain + nexusBackground`；DSH 添加/编辑用 `Form + 隐藏系统底 + 渐变 NexusBackground`；DSH Hub 是平底、控制台是渐变底 | `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Settings/HermesSettingsView.swift:50`、`:145-165`；`Notifications/HermesNotificationCenter.swift:326`；`ios/NexusCore/Sources/NexusCore/SettingsView.swift:104-106`；`DSHViews.swift:431-433`；`DSHConsoleView.swift:601/707-708`、`:901/933-934`；`DSHLegacyStyle.swift:36-39`；`DSHHubView.swift:86` | **P1** | 从设置/通知到 DSH 管理页，行背景、圆角、分组方式、底色都在变；用户立即感觉「三个 App 拼在一起」 | 选一个基准：推荐全部 plain `List` + `scrollContentBackground(.hidden)` + 固定 `Color.nexusBackground`；Hermes 列表补 `.listStyle(.plain)` 和背景；DSH `Form` 改自定义 plain 分组卡片；删除渐变 `NexusBackground`；DSH Hub/控制台统一平背景 | 待修 |
| J-03 | 底部输入栏（Dot/ModelChat/Hermes 旧回退/Codex/DSH Server/Hermes 新） | 5 处 `.ultraThinMaterial` + 1 处 `.thinMaterial` 分裂；3 处 sibling 布局无穿栏却是装饰性毛玻璃；真实穿栏的 Dot/Hermes 无 tint/顶部细线，浅色高亮内容上对比风险 | `ChatView.swift:223-245/461`、`:627-637/780`；`DotView.swift:45/278`；`CodexView.swift:25-26/208`；`DSHViews.swift:145-170/239`；`HermesConversationView.swift:154-156` + `HermesComposerView.swift:168` | **P1** | 同一控件两种材质、部分 blur 无层级意义；真正需要玻璃的底部栏参数不够，滚动时文字可读性不稳；多余 blur 浪费 GPU | 抽共享 `ComposerBar`：有穿栏用 `.regularMaterial` + 顶部 0.5pt `Color.nexusSeparator.opacity(0.6)` + 25–35% 背景 tint；无穿栏改不透明 `Color.nexusBackground`/surface 并移除材质；全 App 一套参数；真机滚动验证 4.5:1 | 待修 |
| J-04 | 全局 / 三级文字 | `textTertiary` 浅色 `#8E8E93` on `#F2F2F7` ≈ **2.92:1**（on `#FFFFFF` ≈3.26:1）；深色 `#636366` on `#000` ≈ **3.51:1**（on `#1C1C1E` ≈2.84:1）；被用于 placeholder、时间戳、section 尾注、通知/会话副文 | `DesignSystem.swift:62`；`HermesTheme.swift:21`；`HermesComposerView.swift:88/133/156/322`；`HermesMessageViews.swift:126/145/148/265/301`；`DesignSystem.swift:411/421/423`；`DSHHubView.swift:73/110` | **P1** | 小字在浅/深背景都低于 4.5:1；placeholder 和状态元信息难读，属可读性/无障碍硬伤 | 将 `textTertiary` 提升到至少 `textSecondary` 对比：浅 `#6C6C70`（4.69:1 on bg）、深 `#98989F`（7.33:1 on black）；tertiary 只留给非文字图标/装饰；逐处复核 11–13pt 小字 | 待修 |
| J-05 | DSH 控制台 / 后台隐私遮罩 | App 切后台/切 App Switcher 时整屏只盖 `.ultraThinMaterial`，底层 DSH 页面内容仍可辨；不是「隐私遮挡」 | `ios/NexusCore/Sources/NexusCore/DSH/DSHConsoleView.swift:61-68` | **P1** | App Switcher 快照可能泄露 DSH 会话/文件/实例信息；与隐私遮罩目的相反 | 改为实色 `Color.nexusBackground` 全屏（推荐）或 `.regularMaterial` + `Color.nexusBackground.opacity(0.7)` scrim；锁图标/文案保留；真机验证 App Switcher 快照不可读 | 待修 |
| J-06 | DSH 控制台 / DSH Hub | 旧 `Palette` 体系未基线化：teal `Palette.accent` 当主 CTA/选中态；卡片 radius 10/12/14/16/18、padding 12/14/16 混用；Demo/Home 卡与 Hub nativeCard 外观不同 | `DSHLegacyStyle.swift:16/44-47`；`DSHConsoleView.swift:243/382-383/436-437/562-563/985/1002-1003`；`DSHHubView.swift:76/113`；App 蓝 accent `DesignSystem.swift:63` / `HermesTheme.swift:22` | **P1** | DSH 像内部旧 App 移植件；teal 主按钮与全局蓝色 CTA 冲突；同一 DSH 列表卡片半径/内边距不统一，三块融合失败 | 以基线 token 重写 DSH 视觉：主 CTA/选中态/链接用 `Color.nexusAccent`（`nexusAgentDsh` 仅保留 DSH 图标/状态/实例徽标）；卡片统一 `NexusRadius.lg` 16 或 `md` 12（二选一）；padding 统一 12/16；移除 LegacyStyle 或仅保留 `nexusCard` 透明 shim；DSHHub 与 Console 用同一卡组件 | 待修 |
| J-07 | DSH 控制台 / 空态主按钮 | 浅色模式下按钮文字固定 `Color.black` 压在 `p.accent`（`#0B6E7F`）上，对比约 **3.55:1**；深色模式则 10.56:1 | `DSHConsoleView.swift:266-275`（`.foregroundStyle(Color.black)` + `p.accent`） | **P2** | 浅色模式主行动文字不达 4.5:1，重要入口显得发灰/难读 | 不写死黑色：浅色用 `Color.white`（on `#0B6E7F` ≈5.68:1），深色用 `Color.black`（on `#40C8E0` ≈10.56:1）；或直接用 `.borderedProminent` + `.tint(p.accent)` 让系统选对比色；或改 `p.accent` 为全局蓝并 inherit | 待修 |
| J-08 | Hermes / 应用内通知横幅 | 浮动通知横幅用不透明 `surface`、radius 12、shadow black 0.12/radius 8/y 2；未用 `.regularMaterial`/`.thickMaterial`，参数低于浮层线 | `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Notifications/HermesNotificationCenter.swift:239-241`；overlay 在 `:268-279` | **P2** | 横幅像普通卡片悬在内容上，圆角偏小、阴影过短，边界与层级不够「浮」；浅/深背景切换时与下方卡片融合或发灰 | `.regularMaterial`（或 `.thickMaterial`）+ radius 16 + 1pt `warning.opacity(0.35)` 描边 + shadow `black.opacity(0.12), radius: 18, y: 6`；保持现有 `.padding(.horizontal, 12).padding(.top, 4)`；真机确认顶部安全区 | 待修 |
| J-09 | DSH 控制台 / 顶栏与实例卡 | 自绘按钮命中区 32–36pt（低于 44pt）；同栏图标权重混用（semibold subheadline vs body vs 10pt semibold）；DSH Mac 原生卡与 DSH 桌面控制台卡都用 `desktopcomputer`，语义重复 | `DSHConsoleView.swift:127-129/155-156/169/174/178/182/186/554-555/557`；`DSHHubView.swift:38`；`DSHConsoleView.swift:981` | **P2** | 横屏/小屏误触；图标粗细不一显得松散；用户分不清「DSH Mac 原生」与「DSH 桌面版」 | 顶栏按钮统一 44×44 命中区（可保留视觉 34pt，`contentShape(Rectangle())` 扩大）；同栏统一 `.body.weight(.medium)` 或系统 toolbar 风格；DSH 桌面卡改 `macwindow`/`globe`/`square.grid.2x2`，Mac 原生保留 `desktopcomputer` | 待修 |
| J-10 | 空态/错误态（原 App / Hermes / DSH） | 三套空态：原 App iOS17 用 `ContentUnavailableView`，Hermes 自绘 icon30，DSH 自绘 56pt 图标 hero；错误态：原 App/Hermes 用 banner，DSH 实例/添加/编辑只有 `.caption` 红字 | `DesignSystem.swift:232-238`；`HermesTheme.swift:199-223`；`DSHConsoleView.swift:236-286`；错误 `DSHConsoleView.swift:279-281/441-443/702-704`；banner `DesignSystem.swift:190-208`、`HermesTheme.swift:133-162` | **P2** | 同类状态三种长相；DSH 错误信息弱化成一行小字，容易被忽略；融合观感不一致 | 抽共享 `EmptyState`（放弃 iOS17 系统分支或全量统一为自绘）+ `ErrorBanner`；DSH 空态改为共享组件，实例/添加/编辑错误用 `ErrorBanner`（可带重试）；DSH 加载失败大卡片保留但复用同一错误组件 | 待修 |
| J-11 | Hermes 会话页 / 回到底部按钮 | 浮动按钮是 `Circle().fill(surface)`，无描边/阴影/材质；叠在白色用户气泡/卡片上时边界消失 | `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Conversation/HermesConversationView.swift:157-168`（`:165` fill） | **P2** | 浮动控件与内容同色时看不见；层级不清，触达感弱 | 加 1pt `separator.opacity(0.6)` 描边 + shadow `black.opacity(0.12), radius: 8, y: 2`；或 `.background(.regularMaterial, in: Circle())` + 同描边；图标保持 accent | 待修 |
| J-12 | 全局 / 辅助字号 | `caption2` 直接映射 `Font.caption2`（11pt），低于技能「辅文 ≥12pt」；大量状态 badge/时间戳/通知/DSH 状态使用 | `DesignSystem.swift:144`；`HermesTheme.swift:92`；`DSHHubView.swift:66`；`DSHConsoleView.swift:330/514/527`；`HermesComposerView.swift:51/56/155`；`HermesNotificationCenter.swift:348/359`；`DesignSystem.swift:411/421` | **P2** | 11pt 在 iPhone 上偏小，尤其叠加 tertiary 低对比（J-04）后更难读；无障碍字号下层级更乱 | 将 `NexusFont.caption2`/`HermesFont.caption2` 改为 `Font.caption`（12pt）或至少 `Font.system(size: 12)`；保留 `caption` 为 12pt、`footnote` 13pt；同步复核 `HermesStatusPill` 高度/内边距 | 待修 |
| J-13 | DSH 控制台 / 顶栏 | 顶栏与空态顶栏用 `p.bg.opacity(0.98)` + 0.5pt 线，既非系统 bar material 也非 `.ultraThinMaterial`，接近不透明纯色硬切；且两条顶栏重复实现 | `DSHConsoleView.swift:190-193`、`:220-223` | **P2** | 与全局玻璃/系统导航栏语言不一致；0.98 半透明在浅/深底上可能造成 2% 色差/边缘发脏；两条顶栏维护分叉 | 无穿栏直接用实色 `p.bg`（建议 `Color.nexusBackground`）并保留 0.5pt 分隔；若要玻璃：`.regularMaterial` + 35% bg tint + hairline；抽共享顶栏组件 | 待修 |

**问题数量：P0 = 0；P1 = 6（J-01–J-06）；P2 = 7（J-07–J-13）；合计 13。** 全部状态：待修（静态审查；未构建/未截图，修复后需构建+真机复验并回填「已验证」）。

## 六、设备/状态覆盖矩阵（实际完成度）

| 维度 | 覆盖情况 | 证据/缺口 |
|---|---|---|
| 浅色 | 静态完成：计算 tertiary 2.92:1、DSH CTA 3.55:1；列出 grouped/plain/背景差异 | 无截图/构建；待真机 |
| 深色 | 静态完成：tertiary 3.51:1（on black）/2.84:1（on #1C1C1E）；DSH 渐变与平底差异 | 无截图/构建；待真机 |
| 横屏 | 静态：Info 已支持 Portrait+Landscape；DSH 顶栏 32–36pt 触控与 6 Tab 风险 | 未旋转实测；DSH 顶栏横屏溢出未验证 |
| 小屏（SE） | 静态：6 Tab 溢出风险；DSH 顶栏固定按钮/长实例名 | 未在 SE 模拟器验证 |
| 大屏（Pro Max） | 静态：DSH WebView/宽屏布局 | 未验证 |
| 首次启动/空态 | 静态：三套空态（J-10）；DSH 控制台空态 hero | 无截图 |
| 有数据/加载/出错/断网/未配对/已配对 | 静态：DSH loading/loadIssue 遮罩；Hermes banner/empty；错误态差异 | 无运行时截图；待构建 |
| 键盘弹出 | 静态：Hermes/Dot safeAreaInset；DSH WKWebView | 未验证键盘动画与穿栏对比 |
| 滚动中/长内容穿栏 | 静态：J-03 材质参数不足；J-13 顶栏无穿栏 | 未滚动实测；无帧率数据 |
| 下拉刷新 | 原 App/Hermes 使用系统 refreshable | 未验证 |
| 弹窗/sheet | 静态：J-02 列表风格切换；J-08 通知横幅；DSH 添加/编辑 Form | 未验证弹窗转场/边界 |
| 返回手势/后台切回 | 静态：J-05 隐私遮罩透出风险 | 未验证 App Switcher 快照 |
| 性能/帧率 | 静态：无 >2 层、无 blur(radius)、无 cell blur、无 UIVisualEffectView；3 处装饰性材质 | 无 Instruments/帧率实测 |

## 七、总评

整体骨架完整，但视觉上仍是「原 App + Hermes + 旧 DSH 壳」三套语言：最大的第一印象问题不是某个像素，而是 6 Tab 让 DSH 入口被系统收进 More，以及设置/列表/背景/圆角/强调色在页面之间来回切。  
毛玻璃用法不统一：3 处输入栏是无效装饰模糊、2 处真实穿栏参数偏薄、隐私遮罩又透出内容；三级文字与 `caption2` 同时压低小字可读性。  
先把 J-01、J-02/J-06、J-03/J-04/J-05/J-08 三组改到位，再按统一问题表清 P2，三块融合观感才成立；所有运行态效果（浅/深色、横屏、键盘、滚动、转场、App Switcher）必须等 Mac 构建/真机截图复核，不能以本静态报告替代。
