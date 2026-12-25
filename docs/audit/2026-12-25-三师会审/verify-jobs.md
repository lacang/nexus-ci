# 三师复验 · 乔布斯：视觉与全局毛玻璃修复验证

- 对象：`lacang/nexus` 分支 `feat/nexus-hermes-dsh-merge` @ **`d9a5469`**（worktree `/opt/data/worktrees/nexus-hermes-dsh-merge`，HEAD 干净；0.8.1(14)）。
- 复验方式：只读静态复核代码 + 对比度计算 + 对照 `jobs.md` / `MASTER-ISSUE-TABLE.md` / `FIX-REPORT.md`；未改代码、未提交、未推送。
- 构建事实（来自 Router）：`nexus-ci` 已成功构建 IPA，SHA-256 `f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`，NexusSelfTest 192/192、Swift tests 179/7 skipped；**本复验未运行真机/模拟器/截图**。
- 判定口径：`已验证`=静态代码/对比度/单测达到原问题要求；`部分修复`=主问题已改但有明确残留；`未修复`=未改；`运行态待真机`=静态参数达标，但浅/深色、滚动、键盘、App Switcher、真机观感仍需截图/真机确认。

## 一、核心结论（3 句）

1. 原审计的核心 P1 基本都落到了代码：5 Tab、DSH 一级可见、DSH 去 teal/渐变、composer 材质、隐私遮罩实色、三级文字对比、caption2 12pt、通知横幅/回到底部按钮参数均可在 `d9a5469` 直接核对；没有发现功能性回归或新的重度视觉问题。
2. 仍有 4 项属于「部分修复」：J-06（保留 `Palette` shim 与少量 20/10/7 间距）、J-09（主顶栏关闭按钮仍 semibold 权重）、J-10（DSH 添加页错误仍是红字 caption、空态仍是独立 hero）、J-13（两条 DSH 顶栏仍重复实现、未抽共享）。
3. 4 项毛玻璃/布局类（J-03/J-05/J-08/J-11）静态达标但**运行态待真机**；并新发现 1 个需真机确认的层级细节：`HermesComposerView` 的 30% tint 位于 `.regularMaterial` 之下，建议复验是否真正形成 30% 染色（P2，非阻塞）。

## 二、逐条复验表（J-01..J-13）

| 编号 | N 编号 | 判定 | 证据（文件:行号） | 复验结论 / 还缺什么 |
|---|---|---|---|---|
| J-01 | N-01 | **已验证** | `RootView.swift:55-81`（TabView：简报/对话/任务/#if os(iOS) DSH/资源，无 6 项）；`Models.swift:112-118`（`NexusTab.primaryTabs` iOS 5 项、macOS 4 项）；`NexusSelfTest/main.swift:269-277`；`DSHHubView.swift:23-60`（DSH 内直接导航本机/Mac） | 5 Tab 成立；DSH 一级可见（iOS）；Mac 原生不再跳“对话”；`NexusSelfTest` 断言已对齐；真机首屏 5 项复核建议保留 |
| J-02 | N-13 | **已验证** | `HermesSettingsView.swift:141-143`、`HermesNotificationCenter.swift:392-394`、`HermesServersView.swift:86-88`、`HermesSessionManagementView.swift:97-99`（plain + scrollContentBackground + background）；`DSHConsoleView.swift:722-724,954-956`（List plain + NexusBackground）；`DSHLegacyStyle.swift:33-36`（平底）；`DSHHubView.swift:93-95`（背景+全局工具栏） | 列表/背景/工具栏统一到 plain + nexusBackground；DSH 控制台仍自定义顶部栏（保留关闭/实例管理，见 J-13）；真机浅/深色复核 |
| J-03 | N-14 | **运行态待真机（静态已达标）** | `HermesComposerView.swift:166-174`（`.regularMaterial` + 顶部 0.5pt `HermesPalette.separator.opacity(0.6)` + 30% tint）；`ChatView.swift:457,775`、`DSHViews.swift:239`、`CodexView.swift:208`（sibling 纯色）；`DotView.swift:227`（已移除 composer）；`HermesConversationView.swift:154-156`（safeAreaInset） | 材质分裂/装饰性 blur 已消除；实际滚动、键盘、亮内容对比需真机；**新发现：tint 层在 material 之前**（见 §四） |
| J-04 | N-15 | **已验证** | `DesignSystem.swift:62`（#6C6C70/#98989F）；`HermesTheme.swift:21`（同值）；原浅 2.92:1/深 3.51:1 → 现 4.69:1/7.33:1；深 surface `#98989F` on `#1C1C1E` = 5.94:1（原 `#636366` 2.84:1） | token 已提升；小字实际渲染请真机抽查 |
| J-05 | N-16 | **运行态待真机（静态已达标）** | `DSHConsoleView.swift:61-70`（`Rectangle().fill(Color.nexusBackground)` 全屏实色，锁图标/文案保留） | 代码已从 ultraThinMaterial 改实色；需真机 App Switcher 快照确认不可读 |
| J-06 | N-17 | **部分修复** | `DSHLegacyStyle.swift:16`（accent=nexusAccent）、`:33-36`（去渐变）、`:40-43`（卡片16/12）；`DSHConsoleView.swift:159-160,255,273,451-452,576-577,1023-1025`（半径/内边距多已归一）；`DSHHubView.swift:128-129`（padding16/radius16） | 已修：teal 主 CTA→蓝、去渐变、卡片主半径 16/12。残留：`Palette`/`nexusCard` shim 仍存在；`DSHConsoleView.swift:235,248,250,257`（spacing 16/20/10）、`:1008`（spacing 3）、`:157-158`（10/5）、`DSHHubView.swift:128` 与 `DSHConsoleView.swift:1023` padding 16 vs 12 仍非统一；属 P2 精修，不阻塞 |
| J-07 | N-18 | **已验证** | `DSHLegacyStyle.swift:16`（accent=#007AFF/#0A84FF）；`DSHConsoleView.swift:264-274`（黑字 on p.accent）；对比计算：黑 on #007AFF = **5.23:1**、黑 on #0A84FF = **5.76:1** | 已达标（≥4.5）；深/浅色真机视觉复核 |
| J-08 | N-19 | **运行态待真机（静态已达标）** | `HermesNotificationCenter.swift:238-241`（`.regularMaterial` + radius `HermesRadius.lg` 16 + warning 0.35 + shadow 0.12/18/6）；overlay `:277-279` | 参数达标；真机浅/深色、顶部安全区/横幅叠层复核 |
| J-09 | N-20 | **部分修复** | `DSHConsoleView.swift:129,167,172,176,180,572`（44×44 命中区）；`DSHHubView.swift:44`（Mac `laptopcomputer`）；`DSHConsoleView.swift:1003`（桌面 `desktopcomputer`，与 Mac 区分）；`DSHConsoleView.swift:154`（caption） | 已修：三项 44pt 命中区、Mac/桌面图标区分。残留：主顶栏关闭仍 `.subheadline.weight(.semibold)`（`:127-128`），而其余按钮继承 `.body`（`:184`），空态顶栏为 `.body`（`:204`）；同栏权重仍未完全统一 |
| J-10 | N-21 | **部分修复** | `DesignSystem.swift:224-241`（旧 `EmptyStateView` 改统一自绘，不再分 iOS17 ContentUnavailableView）；`HermesTheme.swift:186-225`（Hermes 自绘同构）；`DSHConsoleView.swift:277-279,456-458,950`（实例/编辑用 `ErrorBanner`） | 已修：原 App 空态与 Hermes 同构、DSH 大部分错误用 banner。残留：`DSHConsoleView.swift:716-719` 添加页 `saveError` 仍是 `.caption` 红字；`DSHConsoleView.swift:227-284` 空控制台仍是 56pt 独立 hero（非共享空态）；P2 |
| J-11 | N-22 | **运行态待真机（静态已达标）** | `HermesConversationView.swift:166-171`（`overlay(Circle().stroke(HermesPalette.separator.opacity(0.6), 1))` + shadow 0.12/8/2） | 代码已加描边+阴影；白气泡/浅色背景上实际边界待真机 |
| J-12 | N-23 | **已验证** | `DesignSystem.swift:144`、`HermesTheme.swift:92`（`caption2 = Font.system(size: 12)`） | 已从 11pt→12pt；动态字号/StatusPill 高度真机复核 |
| J-13 | N-24 | **部分修复** | `DSHConsoleView.swift:188-191,218-221`（`Color.nexusBackground` 实色 + 0.5pt 线）；`DSHConsoleTopBar`（:117-193）与 `DSHConsoleEmptyTopBar`（:195-223）仍为两个独立 struct | 已修：98% 实色→实色+0.5pt 线，无穿栏；残留：两条顶栏重复实现未抽共享；关闭按钮权重归 J-09；P2 |

**汇总：已验证 5（J-01/J-02/J-04/J-07/J-12）；部分修复 4（J-06/J-09/J-10/J-13）；未修复 0；运行态待真机 4（J-03/J-05/J-08/J-11）。**

## 三、遗留清单（按优先级）

1. **J-06 残留（P2）**：`DSHLegacyStyle.swift` 的 `Palette`/`NexusBackground`/`nexusCard` shim 仍保留（已映射基线，但命名仍是旧体系）；DSH 控制台 `DSHConsoleEmptyState` 仍用 20/10/7/3 等非 8pt 间距，`DSHHubView` 卡片 padding 16 vs `DSHHomeCard`/实例卡 padding 12；建议后续用 `NexusSpace/NexusRadius` 全量替换并删除 shim。
2. **J-09 残留（P2）**：`DSHConsoleView.swift:127-128` 主顶栏关闭按钮仍 `.subheadline.weight(.semibold)`，与同栏 `.body` 按钮及空态顶栏 `.body` 不一致；建议改 `.body` 或 `.body.weight(.medium)`。
3. **J-10 残留（P2）**：`DSHConsoleView.swift:718` 添加页 `saveError` 仍 `.caption` 红字，未用 `ErrorBanner`；空控制台 `DSHConsoleEmptyState` 仍是独立 hero，建议抽共享空态组件（保留配对说明作为内容插槽）。
4. **J-13 残留（P2）**：`DSHConsoleTopBar` 与 `DSHConsoleEmptyTopBar` 重复；建议抽 `DSHConsoleBar` 容器（关闭+标题+trailing actions）。
5. **运行态待真机（P1 验收项）**：J-03 滚动/键盘/亮内容对比；J-05 App Switcher 快照；J-08 通知横幅浅/深色/顶部安全区；J-11 白气泡上的浮钮边界；以及 J-01 真机 5 Tab 首屏、J-02 浅/深色列表、J-04 小字、J-07 CTA 浅/深色。已有 nexus-ci IPA（SHA-256 `f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`），可侧载后逐项截图。

## 四、新发现问题 / 回归检查

1. **新发现（P2，待真机确认）`HermesComposerView.swift:166-170` tint 层顺序**：当前 `ZStack { HermesPalette.background.opacity(0.30); Rectangle().fill(.regularMaterial) }` 把 30% 底色放在 material 之下；若 material 只采样其后方内容/或按自身渲染，30% tint 可能不足以形成预期染色。稳健写法是 `ZStack { Rectangle().fill(.regularMaterial); HermesPalette.background.opacity(0.30) }`（material 在下、tint 在上）。这是层级细节，不阻塞构建；真机滚动时确认对比与颜色后决定是否调序。
2. **无新功能回归**：5 Tab 与 `NexusTab.primaryTabs` 一致；DSH 原生/桌面入口、手机隐私遮罩、通知横幅、空态/错误态改动均为静态正向；未发现引入新 `.ultraThinMaterial`/`.thinMaterial` 装饰性 blur；全项目材料命中仅剩 `HermesComposerView.swift:169` 与 `HermesNotificationCenter.swift:239` 两处 `.regularMaterial`（均为有层级用途的真实浮层/穿栏）。
3. **保留的现状（非本轮回归）**：`DSHConsoleView` 仍是自定义全屏壳顶栏（关闭/实例管理/旋转），未用系统导航栏；这是 DSH WebView 全屏控制台的刻意结构，原 J-13 只要求实色+0.5pt 或共享，已登记为部分修复。

## 五、建议下一步

- 侧载 nexus-ci 的 IPA，在浅色/深色各截：MainTabs 首屏、DSH Hub、DSH 控制台空态/错误态、Hermes 会话滚动时 composer、App Switcher DSH 遮罩、通知横幅、回到底部按钮；逐项把本报告 `运行态待真机` 更新为已验证。
- 下一轮 P2 精修只需处理 §三的 4 项（J-06/J-09/J-10/J-13 残留）+ §四 tint 顺序，不涉及功能语义。
