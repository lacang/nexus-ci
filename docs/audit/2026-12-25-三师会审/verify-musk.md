# 三师复验 · 马斯克：逻辑清晰度与按钮有效性修复验证

- 对象：`lacang/nexus` 分支 `feat/nexus-hermes-dsh-merge` @ **`d9a5469`**（0.8.1(14)；工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`，HEAD 干净）。
- 方式：只读静态复核 + 对照 `musk.md` / `MASTER-ISSUE-TABLE.md` / `FIX-REPORT.md`；未改代码/未提交/未推送；未运行真机（nexus-ci 已成功构建 IPA，SHA-256 `f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`，NexusSelfTest 192/192、Swift tests 179/7 skipped）。
- 判定：`已验证`=代码/单测达到原要求（均需真机交互复验）；`部分修复`=主路径已修但仍有明确残留；`未修复`=未改。

## 核心结论（3 句）

1. 马斯克报告中所有 **P1** 项（M-01..M-10 中 P1 部分）都已有实际代码落点：5 Tab/DSH 统一、Dot 只读、设置中心、clarify cancel、破坏性确认、能力页 CTA、附件成功才清、编辑失败保护、重试语义；`P4ClarifyTests` 覆盖了 clarify 取消协议。
2. 仍有 **8 项部分修复**与 **4 项未修**，均为原 P2：DSH 顶栏重复入口/400ms sleep/重命名静默、通知无 session 行点击无反应、工具“重试”发新消息、重定向无确认、诊断无 loading、禁用无理由、空路径前往、按钮文案统一等；属可延后打磨，不阻塞 0.8.1 已构建功能。
3. 未发现新的死按钮/空 action/破坏性无确认；需真机重点确认 `HermesServersView` 同视图挂 3 个 `.alert` 时断开/清除/删除确认是否都弹出（iOS17 应支持，多 alert 静态风险登记）。

## 逐条表（M-01..M-23）

| 编号 | 原严重度 | 判定 | 证据（文件:行号） | 备注 |
|---|---|---|---|---|
| M-01 | P1 | **已验证** | `RootView.swift:63-80`（5 Tab：简报/对话/任务/iOS DSH/资源）；`DSHHubView.swift:28-46`（DSH 内 NavigationLink 本机/Mac，不再跳对话）；`ChatView.swift:34-36,111-113`（移除 DSH 引擎，默认 Hermes）；`NexusTab.primaryTabs` `Models.swift:112-118` | 6→5 Tab；DSH 一级可见（iOS）；对话/DSH 重复入口消除 |
| M-02 | P1 | **已验证** | `DotView.swift:58`（只读说明）、`:193-225`（只读会话+「进入 Hermes 对话」CTA，无 composer/新会话）；grep 无 `newDotSession`/`TextField("给 Dot` | Dot 仅保留记忆搜索输入；旧 dot 会话接口只读展示 |
| M-03 | P1 | **已验证** | `SettingsView.swift:92-120`（智能体与工作台：Hermes 设置/DSH 实例与配对/通知与权限/帮助与关于；连接状态）；`SettingsView.swift:155-175`（sheet）；`DSHHubView.swift:95`（全局工具栏）；无 `DSHSettingsCard`（grep 0） | Hermes/DSH 设置直达；死卡片删除；DSH 控制台保留关闭/实例管理 |
| M-04 | P1 | **已验证** | `HermesWorkspaceModel.swift:1099-1111`（`answerClarify(... outcome:"cancelled")` + 错误返回/刷新）；`HermesInteractionViews.swift:275-289`（submitting/localError）；`P4ClarifyTests.swift`（2 tests，本地 179 通过） | 失败提示已补；真机/live 网关取消行为待验 |
| M-05 | P1 | **已验证** | `SettingsView.swift:133-141,183-195`（清除本机连接确认）；`RootView.swift:210-223`（LockView 确认）；`HermesConnectionSheet.swift:91,112-121`（清除连接确认）；`HermesServersView.swift:103-122`（断开/清除确认）；`HermesNotificationCenter.swift:406-416`（清全部确认）；`DSHConsoleView.swift:487-500,967-978`（DSH 删除/清除确认）；`HermesWorkspaceModel.swift:259-285`（forgetActiveCredentials 返回错误不吞） | 覆盖登出/清连接/断开/清全部通知/DSH 删除清除；单条通知清除无确认见 M-15 |
| M-06 | P1 | **已验证** | `HermesSettingsView.swift` 无 `HermesMemoryView`/`settings.memory` 行（grep memory-hidden）；文件 `:115-125` 直接跳过记忆入口 | 假入口已隐藏；接口就绪后再恢复 |
| M-07 | P1 | **已验证** | `HermesAutomationsView.swift:23-24`、`HermesMCPView.swift:22-23`、`HermesSkillsView.swift:32-33`、`HermesPluginsView.swift:21-22`、`HermesConfigEnvView.swift:21-22`、`HermesModelSettingsView.swift:37-38`（6 页 `servers.connectAction` → `HermesWorkspaceModel.shared.showConnectionSheet = true`）；`HermesSettingsView.swift` connection sheet 绑定 | 6 个能力页空态都有“去连接”；实际 sheet 弹出/连接回填需真机 |
| M-08 | P1 | **已验证** | `AppModel+Chat.swift:232-234,332`、`AppModel+Providers.swift:159-161,242`（`@discardableResult ... -> Bool`，仅完成且无错误 true）；`ChatView.swift:440-442,758-760`、`DSHViews.swift:222-223`（仅 `if ok` 清附件）；`ChatView.swift:857-863`（新会话成功才清/关） | 附件不再因失败被清空；发送中禁用/loading 未全补（见 N-34/新发现） |
| M-09 | P1 | **部分修复** | `HermesWorkspaceModel.swift:1036,1051-1063`（保存 original；失败重发原消息、刷新 transcript、错误中区分 restored/lost） | 非服务端原子事务，无法保证完整分支恢复；需后端原子 edit/resend；弱网真机待验 |
| M-10 | P1 | **已验证** | `HermesConversationView.swift:47-60,198-211`（会话错误改“刷新”重载；speech 用 lastText 真重播；assistant 失败发继续请求）；`HermesAudioSupport.swift:146,155`（lastText）；`HermesComposerView.swift:63-65`（语音错误无假重试）；`HermesMessageViews.swift:135`；`HermesTheme.swift:133-160`（retryTitle） | 4 类错误语义对齐；真机弱网/TTS 错误待验 |
| M-11 | P2 | **已验证** | `SharedViews.swift:623-627`（上传成功后 `await load()`） | 真机上传刷新/列表高亮待验 |
| M-12 | P2 | **部分修复** | `HermesWorkspaceModel.swift:70,722-724`（isCreatingSession guard）；`HermesSessionsView.swift:165-173,285`（头部/空态 busy/disabled） | Hermes 已防连点；DSH/Codex/ModelChat/旧 Hermes 新建按钮未全部加 busy（M-12 原覆盖多家） |
| M-13 | P2 | **部分修复** | `DSHConsoleView.swift:734,758-760`（`canSave` + 保存 disabled）；`DSHConsoleView.swift:716-719`（saveError 仍是表单底部红字 caption） | 已防无效保存；错误仍不在输入框附近/不自动滚动，见 J-10/N-35 残留 |
| M-14 | P2 | **部分修复** | `DSHConsoleView.swift:127-191`（顶栏 Menu 仍有管理/添加，`:179` toolbar 仍有管理；旋转项已从 Menu 移除）；`DSHViews.swift:321,333-335`（400ms sleep；重命名空/超 80 静默） | 旋转重复已去；管理入口仍双份、sleep 与重命名静默未改 |
| M-15 | P2 | **部分修复** | `HermesNotificationCenter.swift:406-416`（清全部确认）；`:437-438`（单条清除仍直接）；`:467-472`（无 sessionID 行仍 `.contentShape/onTapGesture` 无动作） | 清全部确认已修；无 session 行点击无反应、单条清除无确认/撤销未改 |
| M-16 | P2 | **未修复** | `HermesConversationView.swift:101-102`（tool retry 仍 `model.send(... "tool.retry.prompt")`）；`HermesMessageViews.swift:132` | 失败工具“重试”仍生成新用户消息，非确定性工具重试；需产品确认或改文案/确认 |
| M-17 | P2 | **未修复** | `HermesComposerView.swift:101-113`（redirect 仍 destructive 直接执行；草稿空时 Menu disabled 无说明） | 无重定向确认/禁用原因 |
| M-18 | P2 | **未修复** | `HermesDiagnosticsView.swift:47-62`（刷新/wifi 重连仍 icon-only，无 loading/disabled/结果） | 诊断重连仍无进行中反馈 |
| M-19 | P2 | **部分修复** | 能力页“去连接”已加（M-07）；`HermesSessionManagementView.swift:187,196`、`HermesSessionsView.swift:173`、`DSHViews.swift:132` 仍 disabled 无可见原因 | 仅能力页 CTA 修复；其余禁用理由/accessibilityHint 未补 |
| M-20 | P2 | **未修复** | `SharedViews.swift:446-447`（前往/onSubmit 未禁用）；`:565-567`（trim 后为空直接 return） | 空路径前往仍无反馈 |
| M-21 | P2 | **部分修复** | `HermesRootView` `HermesWorkspaceView.swift:7-22`（toolbar 关闭）；`ios/project.yml:5`（iOS 17.0）；`DSHInstanceStore.swift:375-390`（pair 深链先 preflight，失败管理页）；`NexusApp.swift:15-22`（Hermes sheet）；`RootView.swift:40-47`（DSH 深链） | 关闭按钮/iOS17/DSH preflight/重复 DSH URL 处理已修；Hermes 深链仍以 sheet 打开、未切 Tab（原 A19 部分） |
| M-22 | P2 | **部分修复** | DSH 添加/编辑/实例/扫码 UI 文案迁 CoreL10n（l10n 1739/1739 hardcoded 0）；`DSHConsoleView.swift:476` “完成” vs `HermesSettingsView`/旧 Settings “关闭” vs `HermesConnectionSheet` “取消” 仍混用；删除/清除/断开词未全统一 | 本地化覆盖已修；按钮/关闭/删除词规范未逐页统一 |
| M-23 | P2 | **已验证** | `HermesServersView.swift:10-12,46-70,103-122`（actionBusy/ProgressView/disabled；断开/清除确认）；`HermesConnectionSheet` 清除连接确认 | 服务器重连/断开/清除 busy+确认已修；真机多 alert 表现待验 |

**统计：已验证 11（M-01/02/03/04/05/06/07/08/10/11/23）；部分修复 8（M-09/12/13/14/15/19/21/22）；未修复 4（M-16/17/18/20）；独立“待真机”判定 0（已验证项均需真机交互复验，M-04 已有 P4 单测）。**

## 遗留问题（按优先级）

1. **M-09（P1 残留）**：编辑重发失败只能尽力重发原消息，非原子；需要服务端原子 edit/resend 或更强回滚；当前不会静默不提示（已明确 restored/lost）。
2. **M-12（P2）**：仅 Hermes 新建加了 `isCreatingSession`；DSH Server/Mac、Codex、旧 ModelChat/HermesChat 新建按钮仍可连点。
3. **M-13/M-14/M-15（P2）**：DSH 添加错误仍在底部；顶栏管理双入口/400ms sleep/重命名静默；通知无 session 行点击无反应、单条清除无确认/撤销。
4. **M-16/M-17/M-18/M-20（P2 未修）**：工具重试新消息、重定向确认、诊断重连 loading、空路径前往。
5. **M-19/M-21/M-22（P2 部分）**：其余禁用理由、Hermes 深链 sheet→Tab、按钮文案统一。
6. **真机确认项**：`HermesServersView` 同视图 3 个 `.alert`（`:103/:113/:123`）能否分别弹出；`HermesSettingsView`/`HermesWorkspaceView` 两处 connection sheet 是否会竞态；M-04 live clarify、M-08 失败清附件、M-10 TTS/继续、M-11 上传刷新、M-23 服务器 busy。

## 回归/新发现

- **未发现新的死按钮/空 action/破坏性无确认**：清理连接/通知/服务器均二次确认；`canSave` 避免无效保存；`send` 返回值只清成功附件；clarify 取消→服务端；记忆假入口已去除。
- **新风险（待真机，非确认回归）**：`HermesServersView.swift:103,113,123` 在同一个 `List` 上连续挂 3 个 `.alert`；若真机上只有最后一个生效，断开/清除确认会缺失。建议真机分别点“重连/断开/清除连接/删除”确认；若异常，合并为单一 `confirmationDialog`/alert 状态机。
- **新风险（待真机）**：`HermesSettingsView` 与 `HermesWorkspaceView` 都监听 `workspace.showConnectionSheet` 随时可能双 sheet；能力页 CTA 在 HermesSettingsView 内时应由当前 sheet 呈现，需真机确认不出现无响应/嵌套异常。
- **非回归现状**：M-22 文案混用与 M-15 行点击无反应是原已存在 P2，本轮未引入；M-13 错误红字、M-14 管理双入口也是原状；所有改动未改核心协议/服务端。

## 复验方式与限制

- 本复验为静态 + 已有单测/构建信息；未运行真机/模拟器，不伪造交互结果。nexus-ci IPA 可直接侧载按 §遗留“真机确认项”逐项验证。
- `NexusSelfTest 192/192`、`swift test 179/7 skipped`、`check_localization` 1739/1739 hardcoded 0 来自构建/本机既有结果（本次只读未重跑）。
