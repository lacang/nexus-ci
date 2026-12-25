# Nexus 0.8.3（Build 17）发布说明（候选）

- 日期：2026-12-25
- 分支：`feat/nexus-hermes-dsh-merge`；合并 `fix/tasks-time-decode` @ `3926d17`（`f181254`）、`feat/glass-hermes` @ `9241b10`（`7735fc6`）、`feat/glass-app` @ `f38fd25`（`2beb4d5`）→ 版本/文档/集成提交（基于 `1e0f892` 的 0.6.1 玻璃基底）。
- 版本：**`0.8.3 (17)`**；App 与 `NexusHermesWidgets` 同步；最低系统 **iOS 17.0**（不变）。
- 主题：**0.6.1 玻璃 UI 复刻**（NexusBackdrop/nexusGlass/主题色/App 页/Hermes 页）+ **任务页 P0 时间解码修复**；保留 0.8.2 全部逻辑（全双工语音、DSH 控制台、通知/深链/错误映射、5 Tab、本地化）。
- 状态：**候选；尚未新构建、尚未真机/截图**（`deviceVerified=false`）。历史 0.8.2(16) 候选（run `51747880760`）保留；0.8.3(17) 需 nexus-ci 新构建。未改 `releases/*`、未推 `master`、未 force。

## 一、0.6.1 玻璃视觉复刻

### 1. 全局基底与材质

- **NexusBackdrop**：`chatPaper`（浅 `#FFFFFF` / 深 `#101012`）+ **两枚极淡光斑**（主题色 0.065 / indigo 0.045，endRadius 440/360，14s easeInOut 缓慢漂移，尊重 `accessibilityReduceMotion`）；无强光晕、无 blur、无 LinearGradient。
- **nexusGlass(radius:)**：`#if compiler(>=6.2) && os(iOS)` + `if #available(iOS 26.0, *)` → `.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))`；旧 SDK / iOS < 26 → `.ultraThinMaterial` + `Color.primary.opacity(0.09)` **0.75pt** 描边。单层材质，无 tint/白色高光/渐变折射边/shadow。
- **主题色/外观**：7 色主题（粉/靛/蓝/青/橙/紫/primary）+ 外观（系统/浅/深）；`RootView` `.preferredColorScheme` + `.tint(NexusBackdrop.tint(accentIndex))`；设置页「个性化」7 个 28pt 色点恢复。
- **令牌**：新增 `chatPaper`/`chatFill`（`#F6EDF2` / `#30272D`）；`NexusTokens` 仍为唯一色源；`caption2` 保持 12pt、`textTertiary` 保持 0.8.1 提对比值（有意可读性偏离，见限制）。
- **玻璃组件**：`NexusStatusPill`（0.14 底、7/3 padding、12pt medium）、`NexusStatusDot`、`NexusGlassEmptyState`、`NexusGlassEntryCard`、`NexusGlassSectionHeader`、`NexusGlassIconBadge`；尺寸/圆角沿用 0.6.1（卡/胶囊 18、composer 22、顶栏 29、圆形控件 31）。
- **5 Tab 保留**：仍为 5 个一级 Tab（简报/对话/任务/DSH/资源）；0.6.1 的 4 项自定义玻璃 Dock 未替换系统 TabBar（有意偏离，见限制）。

### 2. App 页（NexusCore）

- **Root / 登录 / 锁定**：`NexusBackdrop` 页底、`preferredColorScheme`/`.tint` 全局联动；登录卡 `.nexusGlass(radius:18)`。
- **对话页**：未连接时用 0.6.1 玻璃胶囊顶栏（radius 29、minHeight 54、短标题 + 副文案 + 状态胶囊）与 `NexusGlassEmptyState`（「未连接 Hermes 服务器」+ 一句说明 + 实色 accent「连接 Hermes」→ 连接 sheet）；已连接仍进入 `HermesWorkspaceView`；引擎选择入口保留；模型 API composer 用 `nexusGlass(radius:22)` 输入胶囊 + 实色发送圆。
- **DSH 页重排**：`NexusGlassSectionHeader("DSH")` + 一行副标题；本机 DSH / Mac 工作台改 `NexusGlassEntryCard`（radius 18、minHeight 105、主题色图标）；远程桌面长说明折叠进 `DisclosureGroup("详情")`；`ConnectionOverviewBar` 玻璃状态卡；实例行/远程入口玻璃卡；原生入口改 `navigationDestination`，保留 prewarm/深链/管理 sheet。
- **DSH 控制台**：顶栏 `.nexusGlass(radius:29)`、minHeight 54、44pt 控件；实例菜单 `Capsule().fill(Color.chatFill)` 避免玻璃盖玻璃；卡片 radius 18；页面底 `NexusBackdrop`；WebView 区保持不透明；隐私遮罩保持实色 `Color.chatPaper`（安全红线）。
- **简报 Dot**：130pt `NexusGlassIconBadge` 视觉锚点、`StatusPill` 状态层次、实色 accent CTA radius 12；保留只读简报/记忆/会话记录与「进入 Hermes 对话」。
- **任务 / 资源·工程 / 设备**：`plain + scrollContentBackground(.hidden) + NexusBackdrop`；任务/工程标题 `NexusGlassSectionHeader(.compact)`；设备 DSH 实例单张玻璃分组卡；无 per-cell 材质。
- **设置 / 引导 / 弹层**：设置恢复「个性化」（外观 + 7 色）并保留「智能体与工作台 / 连接状态 / 帮助与关于」；引导/帮助 5 处平灰底换 `NexusBackdrop`，卡片 glass 18，快捷动作 `chatFill` 胶囊；`UnlockSheet` 改 `List` plain + backdrop；系统 sheet 材质不强制覆盖。

### 3. Hermes 页（NexusHermesKitUI）

- **会话列表**：backdrop + 玻璃 header(29)/搜索(18)/会话行(18)/空态；服务器胶囊 `chatFill`；44pt 命中区。
- **对话页**：backdrop + 自定义玻璃顶栏(29)（返回/电话 44pt，隐藏系统导航栏）+ 回到底部玻璃(22) + composer 仍 `safeAreaInset` 真穿栏；空态/去连接。
- **输入区**：输入胶囊 glass 22、工具条 glass 16；TextEditor 透明；发送 34×34 实色 accent 圆；保留自动朗读/全双工通话/附件/权限/去设置；移除 `regularMaterial`+0.30 tint+0.5pt 线。
- **消息/附件/交互/Markdown**：用户气泡 `chatFill` radius 16 无描边；工具时间线/附件条/审批/追问/问题/编辑 glass 16/18；选项选中 0.14 状态 tint；表格 glass 16，代码块保持 `codeBackground` 实色。
- **通知/通话/诊断/设置**：通知横幅 glass 18（去警告描边与阴影）；通话页 backdrop + 玻璃 header/气泡/62×62 圆形按钮；诊断页玻璃卡；3 个 `Form` 全改 plain List + backdrop；设置根页透明 plain List（不逐行加玻璃），子页卡片 glass 16/18。
- **主题组件**：`HermesPalette` 别名至 `NexusTokens`；`HermesEmptyState` 42pt accent 图标 + title3 + 实色 accent 按钮；`HermesErrorBanner` danger 0.10；`HermesConnectionBanner` glass 18。

## 二、任务页 P0 时间解码修复

- **服务端统一毫秒**：`prototype/projects_tasks_api.py` 新增 `_to_epoch_ms`/`_iso_to_epoch_ms`（秒→毫秒、毫秒保持、数字字符串/ISO/时区/小数秒容错、非法→None）；`/api/tasks/v2` 的 tasks/scheduled/history/我的会话、任务详情事件/时间线全部输出 epoch ms 或 null。
- **iOS 容错解码**：新增 `NexusFlexibleTime`（`ios/NexusCore/Sources/NexusCore/NexusFlexibleTime.swift`），`TaskV2`/`TasksV2Response`/`TaskV2Event`/`TaskV2Detail`/timeline 的时间字段走 `nexusDecodeMillis`；ISO 字符串、秒/毫秒、数字字符串、缺失、null、非法值不再让整页解码失败；非对象条目被过滤。
- **测试**：`prototype/tests/test_projects_tasks_api.py` 新增 5 类时间测试，`python3 -m unittest discover -s prototype/tests -p 'test_*tasks*.py'` **17 tests OK**；`NexusSelfTest` 新增任务时间容错断言（ISO/毫秒/秒/缺失/非法/Response/Detail/格式化）。

## 三、版本 / 工程 / 文档

- `ios/project.yml` 四处版本 `0.8.3`/build `17`；`AppModel.appVersion = "0.8.3"`、`appBuild = "17"`；`NexusSelfTest` 版本/构建断言同步；`ios/build-unsigned-ipa.sh` 默认 `0.8.3`；`.github/workflows/ios-unsigned-ipa.yml` 默认/兜底 `0.8.3`，构建后校验 `CFBundleShortVersionString=0.8.3`、`CFBundleVersion=17`。
- 本地化：Core 904 + UI 925 = **1829 keys**（glass-app 新增 5 key），0 missing / 0 hardcoded / 0 warnings；保留 0.8.2 全部 key。
- 文档：`docs/audit/glass-0.8.3/{061-BASELINE,APP-PAGES,HERMES-PAGES,FIX-REPORT-GLASS}.md`；`docs/RELEASE-NOTES-0.8.3.md`；`docs/merge/NEXUS-MERGE-REPORT.md` §13；`docs/audit/round2/FIX-REPORT-R2.md` 任务时间修复记录；历史文档保留。

## 四、本机验证（2026-12-25，Linux Swift 6.1.2）

- `swift test`（NexusHermesKit）：**189 tests / 7 skipped / 0 failures**。
- 任务 API：`python3 -m unittest discover -s prototype/tests -p 'test_*tasks*.py'`：**17 tests OK**。
- `python3 tools/check_localization.py`：**exit 0；1829/1829（UI 925 + Core 904）；missing 0；hardcoded 0；warnings 0**。
- `python3 -m unittest discover -s tools/tests -p 'test_*.py'`：**38 tests OK**。
- `python3 tools/check_secrets.py --root . --json`：**errors 0 / warnings 0**。
- `bash tests/hermes-compatibility/run_selftest.sh`：**44 tests, ALL SELFTESTS PASSED**；DSH 纯逻辑 harness：**35/35**。
- `swiftc -parse`：全部改动 Swift 通过；`swift package dump-package` 两包 exit 0；`project.yml` YAML / 两个 `xcstrings` JSON 合法。
- **未运行**：`NexusSelfTest`（需 macOS/Xcode）、nexus-ci 0.8.3(17) 新构建、真机/模拟器/截图；`deviceVerified=false`。

## 五、已知限制与待验门禁

1. **Liquid Glass 需 Xcode 26.2 / iOS 26**：`#if compiler(>=6.2) && os(iOS)` + `if #available(iOS 26.0, *)` 才走 `.glassEffect(.regular)`；当前 CI（macos-15 / Xcode 16.4 / Swift 6.1）只能走 `.ultraThinMaterial` + 0.75pt 描边回落版。真实折射/玻璃效果需 `macos-26` + Xcode 26.2 或真机验证。
2. **截图/真机 0 项**：浅/深色、横屏、键盘、滚动、App Switcher、DSH 控制台、VoiceCall、引导、设置主题色、5 Tab 均待真机/模拟器截图；`062-CI-SCREENSHOT-FEASIBILITY.md` 给出 0.8.3 预览脚本方案（`preview-083.sh` 尚未接入 workflow）。
3. **有意偏离 0.6.1**：5 Tab 系统 TabBar 保留（未替换 4 项自定义玻璃 Dock）；composer 工具条合并为一枚 radius16 胶囊；`caption2` 12pt（0.6.1 为 11pt）；`textTertiary` 保持提对比值；系统 sheet 材质不覆盖。
4. **0.8.2 真机门禁仍开放**：AEC/打断/音频生命周期、DSH SE 内存/进程杀、TTS 首句 <500ms、首次引导等设备项未验。
5. **P2/结构性后续**：OAuth/PKCE、三状态源重构、传输栈统一、DSH 双铃铛 UI 完全合并、大文件拆分；`voice_rt`/`voice-live` 仍 experimental；`prototype/server.py` 未改；APNs/远程 Live Activity 等沿用 0.8.1 限制。
6. **新构建未跑**：0.8.3(17) 尚无新 IPA/artifact/verification；需构建 worker 验证 macOS 预构建（NexusGlass `@AppStorage`/`glassEffect` 条件编译、App/Hermes SwiftUI 大改、Core 904/UI 925 catalog、`NexusFlexibleTime`/`Models` 解码、NexusSelfTest 任务与版本断言）。
