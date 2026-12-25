# Nexus 0.8.1（Build 15）发布说明（候选）

- 日期：2026-12-25
- 分支：`feat/nexus-hermes-dsh-merge`（基线 `feat/hermes-official-ios-integration` @ `36a484f`）
- 主题：三师会审（乔布斯/马斯克/奥特曼）修复：导航与融合、全局毛玻璃/设计系统、交互逻辑与本地化。
- 版本：`0.8.1 (15)`（历史构建 14 已废弃/已被 rc2 取代，请勿安装）；**最低系统从 iOS 16.0 提升到 iOS 17.0**（DSH 工作台/隔离网站数据硬要求，消除 iOS 16 无入口与深链静默）。App 与 `NexusHermesWidgets` 同步 0.8.1(15)。
- 状态：候选已发布 GitHub Pre-release **`hermeskit-0.8.1-rc2`**（非稳定版、未经真机验收）；未修改 `releases/*` 生产稳定源、未合入 `master`。`0.8.1 (15)` 已通过 nexus-ci 真实构建成功（run `51729808772` attempt 1 success；代码 commit `9e155bc`；IPA `8,823,447` bytes / SHA-256 `97c6cd1c…`）；`NexusSelfTest 193/193`、Swift tests `179/7 skipped`、本地化 `1756/1756`、新增 10 key 已在 IPA 核对；真机截图仍待完成。第二轮审计 Fix-C 分支（`fix/round2-c-visual`）新增 3 个引导 key，catalog 1759/1759，待重新构建。历史构建 14（`hermeskit-0.8.1-rc`）已废弃并加警告，请勿安装。

## 导航与融合

- **5 个一级 Tab**：`简报`（Dot）/`对话`（Hermes 助理）/`任务`/`DSH`（工作台）/`资源`（工程 + 设备分段）；iPhone 不再出现 6 Tab/More 折叠；工程/设备 ≤2 步可达，运维铃铛/设置仍全局可用。
- **Hermes 助理**：`对话` Tab 默认直接进入 Hermes（默认引擎改为 Hermes；不再需要“对话→引擎→Hermes”）；模型 API/Codex 仍在引擎选择器；移除 DSH Server/Mac 重复引擎入口。
- **Dot 简报**：改为只读总览（状态/简报/记忆/会话记录），移除 Dot composer 与新会话；提供「进入 Hermes 对话」直达。
- **DSH 工作台**：`本机 DSH`、`Mac 工作台`、`远程桌面工作台` 统一在 DSH Tab 内直接导航，不再跳“对话”Tab；DSH Tab 接全局设置/通知工具栏；无实例时直接打开添加实例。
- **设置中心**：全局设置新增「智能体与工作台」（Hermes 设置直达、DSH 实例与配对、通知与权限、帮助与关于）与「连接状态」（Nexus/Hermes/DSH）；删除未使用的 `DSHSettingsCard`；Hermes 设置隐藏不可用的“记忆”假入口。
- **首次使用与帮助**：首次登录弹出可跳过/持久化的欢迎页（Dot/Hermes/DSH 定位与连接方式）；「帮助与关于」包含三块定位、连接方式、术语对照、常见错误与版本。
- **身份统一**：设置/锁屏新增「清除本机连接并退出」二次确认，清 Nexus 登录 + Hermes 全部服务器配置/Keychain + DSH 配对/Keychain/网站数据；设置显示三块连接状态。
- **离线启动**：有保存凭据但网络失败时不再回登录页，显示「网络暂时不可用」与重试（保留 cookie/会话）；`bootstrapOffline` + `OfflineBootView`。
- **草稿不丢**：Hermes `HermesWorkspaceModel.shared` 跨 Tab/引擎/深链 sheet 共享，切到 DSH 再回来草稿/状态仍在；深链 sheet 增加显式关闭按钮。
- **设备页**：新增「DSH 工作台实例」分区；`/api/devices` 失败显示错误 banner + 重试，不再静默用旧数据。
- **Tab 持久化**：`selectedTab`/`resourceSection` 写入 UserDefaults，重启恢复上次 Tab；首次安装默认简报。

## 视觉 / 毛玻璃 / 设计系统

- **底部输入栏**：真实穿栏的 Dot/Hermes composer 统一 `.regularMaterial` + 顶部 0.5pt `Color.nexusSeparator.opacity(0.6)` + `Color.nexusBackground.opacity(0.30)`；无穿栏的旧 Chat/Codex/DSH Server composer 改纯色 `Color.nexusBackground` 并移除装饰性模糊。
- **隐私遮罩**：DSH App Switcher 遮罩改实色 `Color.nexusBackground`（不再透出页面）。
- **通知横幅**：`.regularMaterial`、radius 16、`warning.opacity(0.35)` 描边、shadow `black.opacity(0.12), radius: 18, y: 6`。
- **回到底部按钮**：增加 1pt 分隔描边 + shadow `black.opacity(0.12), radius: 8, y: 2`。
- **可读性 token**：`textTertiary` 浅色 `#6C6C70`、深色 `#98989F`（原 2.92:1/3.51:1 → 4.69:1/7.33:1；surface 上仍复核）；`caption2` 提升为 12pt（原 11pt）。
- **DSH 控制台基线化**：`Palette.accent` 改 `Color.nexusAccent`（teal 仅图标/徽标）；移除渐变背景改 `Color.nexusBackground`；卡片/内边距统一 16/12（Hub 卡片 radius 16/padding 16）；主 CTA 黑字在蓝底上达 5.2:1/6.7:1；DSH 顶栏改实色 + 0.5pt 分隔；顶栏按钮 44×44；图标权重统一；DSH Mac 用 `laptopcomputer`、桌面版用 `macwindow`。
- **列表统一**：Hermes 设置/通知/服务器/会话管理与 DSH 添加/编辑统一 plain `List` + 隐藏系统底 + `nexusBackground`（DSH `Form` 改 `List`）；空态统一自绘 `EmptyStateView`；DSH 错误改用 `ErrorBanner`。
- **DSH 可读性静态缓解**：竖屏时在远程桌面上显示「横屏阅读更完整」提示 + 旋转按钮；原生视口 fallback 增加 `minimum-scale=0.2, maximum-scale=5, user-scalable=yes`，支持双指缩放。

## 逻辑 / 按钮 / 状态（P1 优先）

- **追问取消**：`HermesClarifyCard` 取消向服务端发送 `clarify.respond(outcome:"cancelled")`，失败就地显示错误；新增 `P4ClarifyTests`。
- **破坏性操作**：设置/锁屏清除本机连接、Hermes 清除连接/断开、通知全部清除均二次确认；执行中 loading/disabled；`forgetActiveCredentials` 不再 `try?` 吞 Keychain 错误并显示。
- **附件不丢**：`send`/`sendProvider` 返回成功与否，旧对话/模型对话/DSH Server 仅在成功后清空待发图片/文件；新会话失败保留附件。
- **编辑重发**：rewind+send 失败时尝试重新发送原消息并在错误中明确“原消息已恢复/可能已回退”；不再静默丢原消息（仍非服务端原子事务，见限制）。
- **重试语义**：TTS 错误“重试”真实重新播放（保留 lastText）；语音错误不再显示假重试按钮；assistant 失败“重试”发送继续生成请求；会话级错误按钮改“刷新”并重载会话；`HermesErrorBanner` 支持自定义 retryTitle。
- **新建会话防连点**：`HermesWorkspaceModel.isCreatingSession` + busy/ProgressView；Hermes 会话列表按钮 disabled。
- **能力页 CTA**：自动化/MCP/技能/插件/配置/模型未连接空态增加「去连接」（打开 Hermes 连接设置）。
- **文件上传**：上传成功后 `await load()` 刷新当前目录。
- **DSH 添加**：按配对方式计算 `canSave`，无效输入时保存按钮禁用；错误用 `ErrorBanner`；顶栏菜单移除重复横屏项。
- **DSH 深链**：`nexus://dsh/pair` 先 `DSHPreflight.verify` 再添加，失败打开管理并显示错误；DSH 深链统一由 RootView 消费，避免 NexusApp 重复处理。

## 本地化

- DSH 控制台/扫码/文件面板/实例状态等剩余 UI 原文迁移到 `CoreL10n`；全仓 catalog **build 15 为 1756 keys（UI 908 + Core 848）**，`hardcoded 0`；第二轮 Fix-C 后为 **1759 keys（UI 908 + Core 851）**。
- `tools/check_localization.py` 增加 DSH 模块严格检查：DSH 目录内 `Text/Button/Label/...` 原始中文即使同名 key 存在于 catalog 也判定为 hardcoded（因为 NexusCore catalog 位于 `NexusCore_NexusCore.bundle`，不能靠主 bundle 同名 key）；支持三元字面量检测（不误伤 `CoreL10n.string(...)`）；`tools/tests/test_check_localization.py` 新增 2 个回归测试（25 tests 全过，全部 tools tests 35）。
- 新增引导/帮助/设置/DSH 人话文案均入 catalog；术语“服务商”修正。DSH 首屏/空态去掉 WKWebView/stock/frontend 等术语，技术细节移入帮助/添加页。

## 版本与工程

- `ios/project.yml` 四处版本 0.8.1(15) + `deploymentTarget iOS 17.0`；AppModel.appVersion、NexusSelfTest 断言、`ios/build-unsigned-ipa.sh` 默认同步；保留 knownRegions、Widget target、URL schemes、`NSSupportsLiveActivities`、权限与横屏。
- 未改 `releases/*`；不推 master、不 force。

## 已知限制

- **构建状态**：`lacang/nexus` 原 GitHub Actions 仍被计费阻断；已通过 `lacang/nexus-ci` 免费通道真实构建 **`0.8.1(15)`**（run `51729808772` attempt 1 success，代码 commit `9e155bc`，镜像 `mirror/0.8.1-9e155bc` @ `9f260fb`；IPA `8,823,447` bytes / SHA-256 `97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`；NexusSelfTest 193/193、Swift tests 179/7 skipped、catalog 1756 keys、新增 10 key 已在 IPA 核对）。历史构建 14（run 51724019299）已废弃/被 rc2 取代，请勿安装；Fix-C 分支当前 catalog 1759 keys，需重新构建后取新 IPA（deviceVerified 仍为 false）。预发布：https://github.com/lacang/nexus/releases/tag/hermeskit-0.8.1-rc2 。真机/截图（浅/深色、横屏、键盘、滚动、App Switcher、DSH 配对/插件桥、通知、Live Activity）仍待验证。
- **身份未统一为 OAuth**：Hermes 仍需手动粘贴访问令牌（已补获取步骤/帮助），未实现 Nexus 登录换取 Hermes session 或 PKCE；DSH 仍独立配对。
- **编辑重发非原子**：服务端无原子 edit/resend 时，失败后只能尽力重发原消息，不能保证完整分支恢复。
- **DSH 移动适配**：仍使用桌面 stock 前端 1280px 视口；新增横屏提示/旋转/缩放，但未接入 DSH 移动响应式布局；小屏可读性需真机确认。
- **DSH 内部错误/pairing/preflight 字符串**：部分仍中文直出（未全部 `CoreL10n`）；检查器严格扫描只覆盖 DSH 目录原始 UI 字面量，未覆盖所有非 UI 错误返回；后续继续迁移。
- **P2 未全修**：DSH 400ms sleep/重命名校验、通知单条清除撤销、工具重试文案/行为、重定向确认、诊断重连 loading、部分禁用理由、空路径前往、按钮文案全量统一、错误码映射次于主提示等仍遗留（详见 FIX-REPORT）。
- **无 APNs/远程 Live Activity**、无 Share Extension/Device Access/Notification Service Extension（沿用 0.8.0 限制）。

## 验证摘要（本机真实结果）

- `NexusHermesKit` `swift test`：**179 tests, 7 skipped, 0 failures**（177 + 2 P4Clarify；本轮未改 HermesKit 核心测试）；DSH 纯逻辑 harness **35/35**；本地化 **1759/1759，hardcoded 0**（build 15 时 1756/1756；Fix-C 新增 3 个引导 key）；secrets **errors 0/warnings 0**；fixtures **44 passed**；`tools/tests/test_check_localization.py` **28 passed（全部 tools tests 38）**；Latin token warning **0**（36 条已分类入 glossary 技术词白名单）；`swiftc -parse` 改动 Swift 通过；`dump-package` 两包正常。
- `NexusSelfTest` 本机 Linux 无法编译（SwiftUI/Security），需 macOS CI/本机运行；版本断言 0.8.1、构建断言 15。
- **nexus-ci 真实构建（0.8.1(15)）**：run `51729808772` attempt 1 success；IPA `8,823,447` bytes，SHA-256 `97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`；NexusSelfTest **193/193**、Swift tests **179/7 skipped**；catalog `Core 848 + UI 908 = 1756`，新增 10 个 Hermes UI key 已在 IPA 中核对；Widget `0.8.1(15)`。Fix-C 分支 catalog `Core 851 + UI 908 = 1759`，待 nexus-ci 重新构建；历史 build14（run 51724019299，IPA `f8584fb9…`）已废弃，请勿安装。


## 七、0.8.1(15)：复验回归修复

- **V-NEW-01（P1）**：补齐 Hermes UI 缺失的 10 个 L10n key（`servers.tokenHelpSteps`、`servers.connectAction`、`servers.forget.confirm`、`servers.forget.confirmMessage`、`servers.disconnect.confirm`、`notifications.clearAll.confirm`、`notifications.clearAll.confirmMessage`、`chat.retry.continuePrompt`、`chat.editResend.restoredOriginal`、`chat.editResend.originalLost`）；`chat.retry.continuePrompt` 文案为“请继续上次未完成的回复。”，不再发送 key 名。
- **检查器补盲**：`tools/check_localization.py` 现在校验 `L10n.string/format` 与 `CoreL10n.string/format` 的字面量 key，并按文件所在模块匹配 Hermes/NexusCore catalog（不再因另一模块同名 key 假绿）；`tools/tests/test_check_localization.py` 新增 2 个模块 key 回归测试（25 tests）。
- **V-NEW-02（P1/A13）**：`DevicesView` 实际补上 DSH 工作台实例分区（名称/状态/待配对/已配对；点击打开远程桌面；空态前往 DSH Tab）与 `devicesError` 错误 banner + 重试；`#if os(iOS)` 守卫保证 macOS 预构建。
- **V-NEW-03（P2）**：DSH 配对步骤 catalog key/value 的 `\n` 字面量改为真实换行，与代码运行时换行一致。
- **顺手 P2**：M-20 空路径禁用“前往”并提示；M-18 诊断刷新/重连 loading + disabled；M-17 重定向加确认 alert；M-16 工具重试按钮文案改“再次发送”并在 hint 说明会发送新消息。
- 文档：三份 verify 报告、`VERIFICATION.md`、`DELIVERY.md` 归档到 `docs/audit/2026-12-25-三师会审/`；构建 14 证据保留，构建 15 待发布 worker 回填 IPA/SHA/预发布链接。


## 八、第二轮审计 Fix-C（R2-F-14/15/16/25/34/35/36/37）

- 输入：`docs/audit/round2/{FINAL-ISSUE-TABLE,DARIO-REVIEW,jobs,musk,altman}.md`（原样归档）。
- 视觉/毛玻璃：Codex 图例、Markdown 表头、附件缩略图改实色；DSH loading/error scrim 改全实色；状态 tint 统一 0.14 + 1pt 实色语义描边；结构描边统一 `separator` 不透明；对比度表见 `docs/audit/round2/CONTRAST.md`（正文 ≥4.5:1、非文本 ≥3:1）。
- 设计系统：新增 SwiftPM target `NexusDesignTokens` 作为唯一 token 来源；`DesignSystem` 与 `HermesPalette` 只做别名；`textSecondary/textTertiary` 调整为浅 `#5E5E62` / 深 `#A0A0A7`；composer/消息/DSH 顶栏补 `@ScaledMetric`/Dynamic Type/horizontalSizeClass。
- DSH：删除 `DSHLegacyStyle.swift`（Palette/NexusBackground/nexusCard shim）；`DSHConsoleView` 改用 `NexusFont.caption2`（12pt）与 NexusSpace 8/12/16/24；顶栏合并为 `DSHConsoleBar`（关闭按钮统一 `.body`）；添加页错误改 `ErrorBanner` 并滚动/聚焦；空态复用 `EmptyStateView`。
- 引导：OnboardingView 新增「连接 Hermes」「配对 DSH」快捷动作；DSH 配对 2–3 页；新增 3 key；走查见 `docs/audit/round2/GUIDE-WALKTHROUGH.md`。
- 检查器：`localized` 仅按 decoded runtime key 匹配；catalog 字面 `\n` 报错；新增 3 条回归测试；36 条 Latin warning 入 glossary 白名单后清零（处置见 `LOCALIZATION-WARNINGS.md`）。
- 证据：`TEST-EVIDENCE.md`（4 条真机用例 + fake 流说明 + 截图矩阵），`SCREENSHOT-MATRIX.md`；workflow 保留完整 `ios/build.log` 随 artifact；`deviceVerified` 保持 `false`。
- 本机自测：HermesKit `179 tests / 7 skipped / 0 failures`；tools tests 38 OK；l10n 1759/1759 hardcoded 0 warnings 0；secrets errors 0；fixtures 44；`swiftc -parse`/`dump-package` 通过。真机/新构建待补。
