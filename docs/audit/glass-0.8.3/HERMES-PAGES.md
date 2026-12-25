# 0.8.3 视觉复刻 · Hermes 页（0.6.1 Baseline）

- 分支：`feat/glass-hermes`（独立 worktree `/opt/data/worktrees/nexus-glass-hermes`，基于 `feat/nexus-hermes-dsh-merge` @ `1e0f892`，**仅本地 commit，未 push**）。
- 范围：仅 `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/**`；未改 NexusDesignTokens / NexusCore / 逻辑与协议。`HermesPalette.accent` 来自 foundation 1e0f892 的动态主题色；所有页使用 `import NexusDesignTokens` + `NexusBackdrop()` / `.nexusGlass(radius:)`。
- 依据：`061-BASELINE.md`（e4ce311）、`01-乔布斯-视觉与毛玻璃.md`、`1e0f892` 的 `NexusGlass.swift`。
- 视觉基线打勾：✅ `chatPaper` + 两枚极淡光斑（0.065/0.045，440/360，14s 漂移）用于全部页面底；✅ 单层 `nexusGlass`（iOS26 `.glassEffect(.regular)`，旧 SDK `.ultraThinMaterial` + 0.75pt primary 0.09 描边）；✅ 无自创 tint/白色高光/渐变边/shadow/spring；✅ 无 `Form`（3 处全改 plain List + backdrop）；✅ 无 `.regularMaterial/.ultraThinMaterial` 直接写在 Hermes UI（全部走 `nexusGlass`）；✅ 圆角只用 16/18/22/29/31（0.6.1 已用半径）；✅ 深/浅色都由动态 token + 系统 Material 自适应；无硬编码白/黑底（用户气泡 chatFill 动态、代码块 codeBackground 必要实色）。
- 验证：`swift test` **189 tests / 7 skipped / 0 failures**；l10n **1824/1824**（founding 1e0f892 的 Settings 6 key 已计入；本次未新增 key），hardcoded 0；tools **38 OK**；secrets 0/0；fixtures **44**；所有改动 `swiftc -parse` 通过；两包 `dump-package` exit 0。**未在 Xcode/SwiftUI 类型检查（Linux 只 parse）、未真机/截图**。

## 1. 逐页改前 / 改后

| 页面/组件 | 改前 | 改后（文件:行号） | 0.6.1 原语 | 玻璃后透什么 / 深浅色 |
|---|---|---|---|---|
| 会话列表 `HermesSessionsView` | `HermesPalette.background` 实色；header 无玻璃；会话行实色 surface+1pt 描边；搜索框实色 | `.background(NexusBackdrop())` `:110`；header `.nexusGlass(radius:29)` `:206`；搜索 `.nexusGlass(radius:18)` `:239`；会话行 `.nexusGlass(radius:18)` `:411`；服务器胶囊改 `chatFill` `:316`；按钮命中区 34→44；空态 `HermesEmptyState` `:268-294` | NexusBackdrop + nexusGlass 29/18 + 0.14 StatusPill | 光斑背景 + 会话行滚动内容穿在顶部玻璃栏与卡片下；浅色 chatPaper/粉靛光斑，深色 #101012/低透明光斑；行内文字用动态 primary/secondary，无写死色 |
| 对话页 `HermesConversationView` | 平灰底；无自定义玻璃顶部栏；用户气泡 `stateTintAccent` + 1pt separator 边；回到底部按钮 surface+阴影；空态一行图标+灰字 | `.background(NexusBackdrop())` `:197`；iOS 自定义 `conversationHeader` `.nexusGlass(radius:29)` `:217-247`，隐藏系统导航栏（保留 dismiss 返回，44pt）；手机/空态 `HermesEmptyState` + 条件「去连接」CTA `:91-104`；回到底部 `.nexusGlass(radius:22)` `:188`；composer 仍在 `.safeAreaInset(edge:.bottom,spacing:0)` `:176` 让消息从下方穿过 | NexusBackdrop + nexusGlass 29/22 + chatFill 用户气泡 | 消息流直接压在光斑上；顶部玻璃栏/输入栏有真实滚动内容可折射；浅/深色由 chatFill、primary/secondary、系统 Material 自适应 |
| Hermes 输入区 `HermesComposerView` | 底部 30% tint + `.regularMaterial` + 0.5pt 顶线；TextEditor 实色 surface+1pt 描边；发送按钮 `arrow.up.circle.fill` | 根容器去掉实色/material/线（`:194-200`）；工具条（照片/相机/文件/自动朗读/通话/麦克风）`.nexusGlass(radius:16)`、44pt 命中 `:335`；输入胶囊 `.nexusGlass(radius:22)` `:183`、TextEditor 透明底/无描边；发送 34×34 `Circle(accent)` + `chatPaper` 箭头、禁用 opacity 0.24 `:157-180`；保留自动朗读/语音通话按钮、`fullScreenCover(VoiceCallView)` | 0.6.1 ChatInput 形态：玻璃 plus/toolbar 16、输入胶囊 22、实色圆发送 | 输入胶囊后是会话消息/光斑；浅色 chatPaper/深色 #101012，Material 动态；玻璃为单层，无第三层材质；**偏离**：附件工具条合并为一枚 radius16 胶囊（含多个 44pt 图标）而非独立 46×46 plus 按钮 |
| 消息组件 `HermesMessageViews` | 用户气泡 stateTintAccent+1pt separator 边；工具时间线实色 surface+1pt 描边 | 用户气泡 `chatFill` + radius 16 无描边 `:56-59`；工具时间线 `.nexusGlass(radius:16)` `:330`；助手 Markdown 仍无气泡；工具错误状态保留 danger tint 0.14（状态语义）；代码块保持 codeBackground（必要实色） | chatFill + nexusGlass 16 + 状态 tint | 气泡/卡片后有光斑；浅色粉白、深色棕黑；文字动态 primary/secondary |
| 附件 `HermesAttachmentViews` | 附件/待发送条实色 surface+1pt 描边 | 附件条 `.nexusGlass(radius:16)` `:114`；仅失败时保留 danger 1pt 边框 `:115-117`；预览占位保留 groupedFill（图像占位必要实色） | nexusGlass 16 + 失败状态描边 | 待发送/消息附件卡片后有消息流/光斑；深浅色动态；失败红边在浅深色均可见 |
| 追问/审批 `HermesInteractionViews` | 审批/追问整卡实色 warning/info tint + 1pt 描边；问题块实色 surface；编辑重发 TextEditor 实色 surface | 审批卡 `.nexusGlass(radius:18)` `:130`；追问卡 `.nexusGlass(radius:18)` `:295`；问题块 `.nexusGlass(radius:16)` `:350`；编辑重发编辑器 `.nexusGlass(radius:16)` `:459`；选项未选中改 chatFill、选中 stateTintAccent（保留状态色）+ 1pt 边 | nexusGlass 18/16 + status tint 0.14 | 卡片后是消息流/光斑；warning/info 仅做图标/文字/选中 tint，不再整卡实色；深浅色动态 |
| Markdown `HermesMarkdownText` | 代码块/表格实色 surface/codeBackground+1pt 描边 | 表格 `.nexusGlass(radius:16)` `:203`；代码块保留 codeBackground（必要实色）、边线改 separator 0.6 `:182-185`；行内代码保留 codeBackground | nexusGlass 16 + 必要实色代码底 | 表格透出光斑；代码块保持可读实色（清单说明）；浅/深色由 codeBackground 动态 |
| 通知中心/横幅 `HermesNotificationCenter` | 横幅 `.regularMaterial` + warning 0.35 描边 + black 0.12/18/6 阴影；页面平灰底 | 横幅 `.nexusGlass(radius:18)` `:240`（无阴影/彩色描边）；页面 `.background(NexusBackdrop())` `:393`；列表 plain + scrollContentBackground hidden `:390-394`；空态 `HermesEmptyState` `:365` | nexusGlass 18 + StatusPill | 横幅浮在通知列表/光斑上，透出下方内容；浅深色系统 Material；无写死阴影/描边 |
| 音频/诊断 `VoiceCallView`、`HermesDiagnosticsView` | 通话平灰底、气泡实色 surface+描边、控件实色圆；诊断卡片 surface | 通话 `.background(NexusBackdrop())` `:24`；header `.nexusGlass(radius:29)` `:105`；气泡 `.nexusGlass(radius:18)` `:138`；静音/挂断 62×62 `.nexusGlass(radius:31)` `:211,229`；诊断页 backdrop `:39`、两张信息卡 `.nexusGlass(radius:18)` `:103,119` | NexusBackdrop + nexusGlass 29/18/31 | 通话记录文字/气泡/控件透出光斑；静音/挂断按钮为玻璃圆，图标语义色（accent/danger）；浅深色动态 |
| 设置根页 `HermesSettingsView` | 平灰底 plain List | `.background(NexusBackdrop())` `:144`，`.listStyle(.plain)+.scrollContentBackground(.hidden)` `:142-143`；保留 0.6.1 透明行、不逐行加材质（性能红线） | NexusBackdrop + 透明 plain List | 行后是 0.6.1 光斑背景；系统导航栏/sheet 提供第二层材质；深浅色由系统 List/Material |
| 设置子页（`HermesConnectionSheet`/`Servers`/`Automations`/`MCP`/`Skills`/`Plugins`/`ConfigEnv`/`Memory`/`ModelSettings`） | 3 个 `Form`（Connection/Automations/新建模型）+ 6 处平灰底 + 实色 surface 卡片 | 3 个 Form 全改 `List` plain + `.scrollContentBackground(.hidden)` + `.background(NexusBackdrop())`（Connection `:22/103-105`、Automations `:213/295-297`、SessionManagement 模型 sheet `:332/386-388`）；其余页背景全换 `NexusBackdrop`；列表卡片 `.nexusGlass(radius:18/16)`（Plugins `:113`、ConfigEnv `:73,96,146`、Skills `:90,159,193`、MCP `:163`、Model `:137,227,252`、Automations `:184,268`、Servers 等） | nexusGlass 18/16 + 透明 List | 卡片后是光斑与滚动列表内容；表单输入框保留系统控件（可读性/键盘必要），外层为玻璃卡片；浅/深色随系统 |
| 关于/引导卡 `HermesWorkspaceView` | 关于页平灰底 + 实色 `HermesInlineMessage` | 关于页 `.background(NexusBackdrop())` `:108`；通知横幅 overlay 使用全局 glass 横幅；`HermesRootView` 无额外材质 | NexusBackdrop + 系统导航栏 | 关于页文本/隐私说明压在光斑上；sheet 是系统材质；深浅色动态 |
| 主题共享组件 `HermesTheme` | `HermesEmptyState` 30pt 灰图标 + 系统 `borderedProminent`；`HermesErrorBanner` danger 0.10（1e0f892 已改）；StatusPill 0.14 | `HermesEmptyState` 42pt accent 图标 + title3 bold + body 说明 + 实色 accent 圆角12 按钮（无系统表单/无阴影）`:177-219`；`HermesErrorBanner` danger 0.10 `:152-154`；`HermesInlineMessage` 保留状态 tint + 1pt 边（状态提示） | 0.6.1 empty/status/error 形态 | 空态直接压在 backdrop 上（0.6.1 空态不是玻璃卡）；浅色图标/按钮 accent，深色继承；正文/说明 dynamic |
| 连接/状态组件 | `HermesConnectionBanner` tint+1pt 边；`HermesServerChip` 实色 capsule | `HermesConnectionBanner` `.nexusGlass(radius:18)` `:56`；服务器胶囊改 `chatFill` `:316`（不叠第二层材质）；`HermesStatusPill`/dot 保持 0.14 胶囊/8pt 纯色点 | nexusGlass 18 + StatusPill 0.14 | 状态条浮在内容/光斑上；胶囊内是引擎/连接信息；浅深色由 status 色/动态色承载 |

## 2. 必要实色 / 非玻璃清单（按 0.6.1 允许）

- 用户消息气泡：`Color.chatFill`（0.6.1 原文，非玻璃）。
- 代码块/行内代码：`HermesPalette.codeBackground`（必须实色保证等宽文本对比）。
- 图片/附件占位：`HermesPalette.groupedFill`（内容占位）。
- 状态语义底：`stateTintWarning/Info/Danger/Accent` 0.14 + 1pt 状态边（审批/追问/工具错误/连接状态；0.6.1 状态语言）。
- 发送/挂断等实色圆形按钮：`HermesPalette.accent` / `danger`（0.6.1 ChatInput 发送圆为实色；符合基线）。
- 系统 sheet / 系统导航栏 / 系统 `ContentUnavailableView`（间接通过 EmptyStateView 在 Core；Hermes 用自绘 0.6.1 空态）。

## 3. 与 061-BASELINE 的差异 / 遗留

1. **底部导航仍是系统 5-Tab**：本轮只改 `NexusHermesKitUI`；0.6.1 自定义玻璃 Dock（radius30）需在 App/Root 层做，不在本分支范围。
2. **Composer 工具条合并**：当前用一枚 radius16 玻璃胶囊承载照片/相机/文件/自动朗读/通话/麦克风（44pt 命中），输入胶囊 radius22；未拆出独立的 46×46 plus 按钮和输入胶囊内 mic（功能未变）。后续集成可拆为 `Menu` plus + input capsule 内 mic，保持 0.6.1 精确布局。
3. **空态组件**：会话/设置子页仍用 `HermesEmptyState`（0.6.1 自绘形态：大图标+标题+说明+实色按钮），未替换成 foundation 的 `NexusGlassEmptyState`（后者是玻璃卡；0.6.1 空态本无玻璃卡）；如需统一 API，可在页面层替换，不影响本轮视觉。
4. **设置子页卡片**：根设置页按 0.6.1 透明 plain List 不逐行加玻璃（性能红线）；子页功能列表用 `nexusGlass(radius:18/16)` 卡片；未自创分组玻璃。
5. **未验证**：本机 Linux 无 SwiftUI/UIKit，仅 `swiftc -parse` + 纯逻辑 `swift test`；`glassEffect` iOS26 分支、系统 Material 实际折射、深/浅色/横屏/键盘/滚动/App Switcher 均需 Xcode 26.2/macOS 或真机截图；**未真机，不宣称截图通过**。
6. **l10n**：本次未新增 key，仍 1824/1824（1e0f892 的 Settings 个性化 6 key 已含）；hardcoded 0。
