# 04 · 本地化：官方 Web/Desktop 资源结构、术语对照与 iOS String Catalog 启示

- 证据：`apps/shared/src/i18n.ts`、`web/src/i18n/*`、`apps/desktop/src/i18n/*`、`apps/desktop/src/i18n/registry.ts`、`backend-packs.ts`、`profile-provider.tsx`、`plugin-i18n.ts`、`apps/desktop/src/i18n/{zh,zh_approval,zh_clarify,zh_error_codes,zh_notifications}.ts`、`apps/shared/src/gateway-contract.generated.ts`。
- 对照对象：`/opt/data/nexus-hermeskit-research/mobile-ux/03-glossary-zh-hans.md`（M1 术语种子，下称 `M1-03`）。

## 1. 一句话结论

官方客户端有成熟的 i18n 资源层，但它是 **TypeScript 嵌套对象 + 运行时合并**，不是 iOS String Catalog；语言 id 用 `zh`（不是 `zh-Hans`），服务端语言包 surface 只有 `core|tui|desktop`。**M3 应借鉴它的“嵌套命名空间、缺失回落英文、部分覆盖、运行时校验”思想，但必须新建 `Localizable.xcstrings`（en 源 + zh-Hans）并覆盖主 App/Widget/Share/Intents/InfoPlist；不能直接把 desktop 的 `zh.ts` 或 `i18n.catalog(surface:'desktop')` 当作 iOS 资源。** 现有官方 zh 术语并不统一，搬运前必须按第 5 节冻结。

## 2. Web 的资源结构

- **17 个语言**：`en, zh, zh-hant, ja, de, es, fr, tr, uk, af, ko, it, ga, pt, ru, hu, ar`（`web/src/i18n/context.tsx:5-40`）；`Translations` 接口约 972 行，嵌套命名空间（`common`, `app`, `chat`, `settings`, `cron`, ...），字段可为 `string` 或函数（`web/src/i18n/types.ts:1-60` 起）。
- **完整 locale 文件**：如 `zh.ts` 810 行、`en.ts` 984 行；`zh.ts` 是 `Translations` 全量对象（`web/src/i18n/zh.ts:1-80`）。`defineLocale` 只是把 partial overrides 与 `en` 深合并的 helper（`web/src/i18n/define-locale.ts:1-12`），但当前 web 的 zh 基本全量手写。
- **运行时选择**：`I18nProvider` 从 `localStorage['hermes-locale']` 读，默认 `'en'`；`setLocale` 写 localStorage；`applyDocumentLocale(locale)` 更新 `<html lang/dir>`（`web/src/i18n/context.tsx:42-98`）。**Web 不读系统语言、也不走 `display.language`**；M3 不应照抄这个“localStorage 默认 en”的策略（iOS 应用系统语言/App 内设置）。
- **endonym 元数据**：语言选择器显示 native name，来自共享 `LOCALE_ENDONYMS`（如 `zh: '简体中文'`, `zh-hant: '繁體中文'`）（`apps/shared/src/i18n.ts:166-190`；`web/src/i18n/context.tsx:42-48`）。
- **共享 helper**：
  - `mergeTranslations` 深合并：嵌套 record 递归，字符串/函数/数组整体替换；`undefined` 跳过（`apps/shared/src/i18n.ts:21-40`）。
  - `formatPositional`：把 pack 的 `{0}`/`{1}` 模板套到英文函数的参数上；`adaptStringOverrides` 在 base 是函数而 override 是字符串时包装成 positional formatter（`:42-76`）。
  - `unflattenMessages`：把 `a.b.c` 扁平 key 还原成嵌套；按 base 的最长 key 段处理含 `.` 的 key（`:81-140`）。
  - `flattenMessageKeys`：输出所有叶子 key（含函数叶子）用于校验（`:142-164`）。
  - `LOCALE_ENDONYMS` 与 `RTL_LOCALES`（只有 `ar`）；无国旗（`:166-199`）。

## 3. Desktop 的资源结构

### 3.1 内置资源

- **9 个 bundled locale**：`en, zh, zh-hant, ja, ar, ru, fr, de, es`（`apps/desktop/src/i18n/catalog.ts:1-28`；`apps/desktop/src/i18n/types.ts:57-63`）。`Locale = string`，因为运行时还会注册插件/后端语言（`types.ts:63`）。
- `zh.ts` 是一个巨大的 `TranslationOverrides`（partial 覆盖英文），按主题 import 子文件：`zh_approval`, `zh_clarify`, `zh_connector_card`, `zh_error_card`, `zh_error_codes`, `zh_first_run`, `zh_inbox`, `zh_notifications`, `zh_settings`, `zh_session_commands`, ...（`apps/desktop/src/i18n/zh.ts:1-40`）。子文件如 `zh_approval.ts` 是 `Partial<ApprovalCopy>`（`zh_approval.ts:1-80`），`zh_clarify.ts` 等。
- 语言选择与持久化：
  - `LOCALE_OPTIONS` 含 id/name/englishName/configValue；`zh` 的 configValue 是 `'zh'`，`zh-hant` 是 `'zh-hant'`（`apps/desktop/src/i18n/languages.ts:11-70`）。
  - `LOCALE_ALIASES` 把 `zh-Hans`、`zh-CN`、`zh_CN`、`zh-hans-cn` 映射为 `zh`；`zh-TW`/`zh-HK`/`zh-Hant` 映射为 `zh-hant`（`:133-155`）；`normalizeLocale` 用别名表，未识别则回落英语（`:212-220`）。
  - `I18nProvider` 启动时读 `config.display.language`；若支持则使用；否则用 `machineProfile.locale` 推断；若仍无则 `DEFAULT_LOCALE='en'`；配置读取失败最多重试 10 次（3s 间隔），最终回落 English（`context.tsx:160-250`）。
  - `setLocale` 先本地切换，再把 `display.language` 写回 config（`withConfigDisplayLanguage`），保存失败回滚（`context.tsx:275-320`）。**所以 Desktop 的 UI 语言是服务端配置 `display.language` 的一部分；移动端应与系统/App 设置一致，不要直接改服务端配置。**
- **运行时语言包**（关键机制）：
  - `registry.ts` 的层顺序：`bundled <id>`（或 en）→ redesign shell overlay → 注册项（按到达顺序，后者覆盖）；`backend` / `plugin:<id>` 的注册是 partial，合并到 bundled/English 上；`registerAppLocale` 可注册/替换一个 source；`replaceAppLocaleSource` 原子替换；`unregisterAppLocaleSource` 卸载（`registry.ts:1-180`）。
  - `backend-packs.ts`：调用 `i18n.languages` 和 `i18n.catalog {lang, surface:'desktop'}`；只把“有 desktop strings”的语言放进 picker；`i18n.catalog` 返回 flat `{key: string}`；缺失/旧后端静默，不空白 UI（`backend-packs.ts:1-139`）。
  - `profile-provider.tsx`：连接打开/语言变化/profile 切换时 `syncBackendLocalePacks`；切 scope 先保留上一层直到新答案，原子替换；后端无法回答则 drop 上一层的 backend layer，避免串 profile（`profile-provider.tsx:33-92`）。
  - `plugin-i18n.ts`：插件可注册 `registerAppLocale(id, registration)`（source `plugin:<id>`）；插件自己的 `ctx.i18n.t` 也读 app runtime locale（`plugin-i18n.ts:1-80`、`:183-185`）。
  - `plugin-catalog` / `Language Packs` 文档是同一回事：语言包插件 + `<HERMES_HOME>/locales/<lang>.yaml` 覆盖；`hermes plugins validate` 校验 key/placeholder（M1 `[LANG]`）。
- **服务端契约的 surface 限制**：`LocaleSurface = 'core' | 'tui' | 'desktop'`；`I18nCatalogParams` 只有 `profile?`、`lang`、`surface?`；`I18nCatalogResult` 是 flat `messages`（`gateway-contract.generated.ts:2192-2225`）。**没有 `mobile`**；`i18n.languages`/`i18n.catalog` 是 `i18n.*` RPC（`:7356-7358`）。M3 不能拿 `surface:'desktop'` 的 JSON 当 iOS 的主 UI 资源；可以从服务端拿 `core` 的少量静态消息用于错误/通知兜底。

### 3.2 key 组织

- 顶层是功能域：`common`、`app`、`chat`、`settings`、`cron`、`profiles`、`skills`、`plugins`、`agents`、`notifications`、`assistant`、`statusStack` 等；子层按页面/组件/状态。
- **函数值 = 复数/插值**：例如 `statusStack.subagents: count => \`${count} 个子代理\``（`zh.ts:3888`）、`session.queued: count => \`${count} 条排队\``（`zh.ts:3780`）；`notifications.native.approvalTitleNamed: session => \`需要批准 — ${session}\``（`zh.ts:365`）。这些在 String Catalog 里要变成 `%lld`/`%@` + plural，不能原样搬 JS。
- **pack 的占位符是 positional**：`{0}`/`{1}`；`adaptStringOverrides` 把字符串 pack 转成 positional function；`formatPositional` 缺参数渲染空（`apps/shared/src/i18n.ts:42-76`）。Web 用的是 named `{what}`/`{detail}`（`web/src/i18n/en.ts:1-30`）。M3 需统一为 Apple 的 `%@`/`%lld`/`%1$@`，不要混用 `{0}`。
- 部分覆盖是设计：`TranslationOverrides` 每个 key 可选，未知 key 会让 TS 编译失败（`apps/shared/src/i18n.ts:5-15`）；运行时取第一命中层，缺 key 回退 English。M3 的 lint 应检查“所有 key 都有 zh-Hans”，而不是依赖回退。

## 4. Locale id 对照

| 场景 | 简体 | 繁体 | 说明 |
|---|---|---|---|
| 官方 Desktop/Web/服务端 | `zh` | `zh-hant` | Desktop `LOCALE_OPTIONS`/`LOCALE_ALIASES`；Web `Translations`；`display.language` |
| 别名输入 | `zh-Hans`, `zh-CN`, `zh_CN`, `zh-hans-cn` | `zh-TW`, `zh-HK`, `zh-Hant` | Desktop `languages.ts:133-155` 映射；不是 canonical id |
| Apple / Xcode / String Catalog | `zh-Hans` | `zh-Hant` | iOS 标准 BCP-47；App Store 元数据 |
| 服务端语言包 `provides_locales` | `zh` 或 `zh-hans`（看实现） | `zh-hant` | `[LANG]` 示例用 `zh-hant`；与实现单元确认 |
| 移动端 `client.kind` | `mobile` | — | 只是身份，不是 locale |

**M3 映射建议**：iOS 内部统一 `zh-Hans`；调用服务端 `display.language`/`i18n.catalog` 时映射为 `zh`；读服务端 `display.language` 时把 `zh` 映射回 `zh-Hans`。不要让同一个字符串里出现 `zh-Hans` 与 `zh` 两个 canonical 值。

## 5. 与 M1-03 术语表的对照（差异/需冻结）

> 对照结论：M1-03 的多数种子可用；但官方 Desktop 现有 zh 与 M1-03 在 4 组词上不一致，M3 必须选一套并冻结，否则同一产品会出现混用。

| 概念 | M1-03 建议 | 官方 Desktop zh 现状（证据） | M3 建议 |
|---|---|---|---|
| Agent（通用） | 智能体 | 多为“智能体”（`zh.ts:158`, `:632`, `:759`），但 `statusStack.agents: '代理'`、`subagent: '子代理'`（`zh.ts:3878-3888`）；`zh.ts:185` “代理就绪后”、`:671` “代理永远不会看到密码” | **智能体 / 子智能体**；`Hermes Agent` 保留品牌；不写“代理”（proxy 才用） |
| Approval（名词/模式） | 审批 | `审批模式`、`审批超时`、`safetyApprovals:'审批'`（`zh.ts:586`、`:1053-1054`）；`jumpToApproval:'需要审批'`（`zh_approval.ts:11`） | **审批（名词/模式/流程）** |
| Approve（动作/标题） | 未单列；M1 用“允许一次/始终允许/拒绝”对 Allow/Deny | `approvalTitle:'需要批准'`、`approveAction:'批准'`（`zh.ts:364-366`）；`zh_notifications.ts:10-11` “需要批准”；`approvedUser` 等用“批准” | **appoval 动作 = 批准**；`Allow` = 允许；`Deny/Reject` = 拒绝；标题用 `需要审批` 或 `需要批准` **二选一冻结**（推荐“需要审批”，动作“批准”，避免同句“需要批准 / 批准”） |
| Provider（模型/服务） | 服务商 | `providers:'提供方'`（`zh.ts:637`）；`语音服务商`（`:346`）；`其他提供方`（`:2067`）；`模型提供方`（`:2360`）；`子智能体提供方`（`:1200`） | **服务商**（M1 统一）；“模型服务商”；不要“提供方/服务商/供应商”三混 |
| Session / Chat | 会话 / 对话 | `session:'会话'`（`zh.ts:450`）；`chat:'对话'`（`:821`、`:3392`）；错误里用“聊天”（`:4869` 等） | **会话 / 对话**；动作/说明避免“聊天”与“对话”混用 |
| Routine / Cron | 例行任务 / 定时任务 | `cron:'定时任务'`（`zh.ts:3225`、`:3469`）；`排程`用于 schedule（`:3232`、`:3282`）；`例行任务`出现于 `:2136` | **Routine=例行任务；Cron/Scheduled=定时任务**；`排程`仅作动词/“排程”字段，可保留但不要当顶级名词 |
| Live voice / voice message / dictation / read aloud | 实时语音 / 语音消息 / 听写 / 朗读 | 一致：`实时语音`、`语音消息`、`听写`、`朗读`（`zh.ts:354-361`、`:492`、`:1456-1458`、`:3637-3647`、`:4965`） | 沿用 M1-03 |
| Not delivered | 未送达 | `未送达`（`zh_clarify.ts:18`、`zh_error_codes.ts:21`） | 沿用；`未送达 · 重试` |
| Pairing | 配对 | Desktop 平台配对用“关联”（`zh.ts:2875`），`pairingLockedOut` 用“批准失败…锁定” | 设备/推送用 **配对**；平台账号配对若服务端已有“关联”，在移动端可保留“配对”并加括注；M3 与产品确认 |
| Subagent | 子智能体 | `子代理`（`zh.ts:3881`、`:3888`）与 `子智能体`（`:600`、`:1202`）并存 | **子智能体** |
| Notification categories | Agent Replies=智能体回复；Approvals & Questions=审批与提问；Automations & Deliveries=自动化与投递；Gateway Status=网关状态；Sub-agent Completions=子智能体完成 | Desktop native kinds 是 `approval/input/turnDone/turnError/backgroundDone/inbox/credits/plugin`，不是 mobile 类别；`inputTitle:'需要输入'`、`turnDoneTitle:'Hermes 已完成'`、`backgroundDoneTitle:'后台任务已完成'`（`zh.ts:363-383`） | 移动端用 M1 类别；**映射**到 desktop 语义时用 `需要审批/需要输入/已完成/后台任务已完成`；不要直接把 native kind 字符串当 UI 标签 |
| 通知标题 | 审批与提问/等待你的审批 | Desktop `需要批准`/`需要输入`（`zh.ts:364`、`:374`）；`zh_notifications.label:'需要批准'` | 锁屏/通知标题可用“需要审批”（或“需要批准”）；App 内类别用“审批与提问”；不要混用“批准/审批”在同一句 |
| 错误 | 未送达/重试/失败 | `SESSION_NOT_OWNED` “聊天已在别处打开”、`disk_full` “磁盘已满”（`zh_error_codes.ts:28-32`） | 保留桌面已有错误码文案思路；M3 可复用翻译记忆 |
| 配置档案 | 配置档案 | `配置档案`（`zh.ts:4465`、`:1548`）；也有 `profile` 原样（`zh.ts:1626` “profile”） | 移动端用“配置档案/智能体”，但 `profile` 字段保留英文 |

**M1-03 需要补充/修订的两点**：
1. M1-03 把 Approval 统一成“审批”，但官方 Desktop 对“批准动作”用“批准”；建议在术语表增加 `Approve=批准`、`Approval=审批`、`Allow=允许` 三条，避免 M3 把 Approve 按钮译成“允许”。这是**动作 vs 流程**的区别，与审批/允许的语义不同。
2. M1-03 的“按钮 Allow once/Always allow/Deny”与 Desktop 现有 `run/允许本会话/始终允许/拒绝` 不完全一致（Desktop `zh_approval.ts:4-12` 有 `run:'运行'`、`allowSession:'允许本会话'`、`alwaysAllow:'始终允许'`、`reject:'拒绝'`、`allow:'允许'`、`deny:'拒绝'`）。M3 应按服务端 `choices` 实际值渲染（`once/session/always/deny`），不要硬编码四个按钮文案；`zh_approval.ts` 可直接作为翻译记忆。

## 6. iOS String Catalog 方案

### 6.1 目标结构

```
HermesMobile/Resources/Localizable.xcstrings          # 主 App；en 源 + zh-Hans
HermesMobile/Resources/InfoPlist.xcstrings            # 相机/麦克风/照片/日历/健康/Face ID 用途说明
HermesMobile/Resources/AppShortcuts.xcstrings         # App Intents/Siri 短语（若用 AppShortcuts）
HermesLiveActivityExtension/Localizable.xcstrings     # Widget/Live Activity 独立 bundle
HermesShareExtension/Localizable.xcstrings            # 分享扩展
HermesIntents/Localizable.xcstrings                   # App Intents（若独立 target）
HermesNotificationServiceExtension/Localizable.xcstrings
```

- 每个 target 必须把 `.xcstrings` 加入 **该 target** 的 Copy Bundle Resources；Widget/Extension 不共享主 App 的 Localizable 表（会取不到）。可以建共享 `HermesLocalization` framework，但必须显式用对应 Bundle/表。
- `developmentRegion = en`；`knownRegions = [en, zh-Hans]`（后续 `zh-Hant`）；`SWIFT_EMIT_LOC_STRINGS = YES` 让编译器提取 SwiftUI 字面量。String Catalog 源语言 English，每个 key 补 `zh-Hans`。
- `shouldTranslate=false` 给协议字段/工具名/模型名/产品名；`Text(verbatim:)` 仅用于这些，不用于 UI 文案。

### 6.2 Key 设计（与 Desktop 命名空间对齐）

- 用语义 key，命名空间对齐 Desktop 的顶层域，便于从 `zh.ts` 迁移翻译记忆：
  - `common.*`（save/cancel/retry/close/copy/loading…）
  - `chat.*`（composer/status/action/queue/steer/stop/error）
  - `agent.*` / `agents.*`（智能体、群聊、roster）
  - `session.*`（会话列表/标题/搜索/切换）
  - `approval.*` / `clarify.*`（标题、按钮、超时、跳过、多问题）
  - `tool.*`（running/failed/awaitingApproval/result）
  - `notif.*`（类别、来源、pairing 状态、native 标题/动作）
  - `liveActivity.*`（working/needsYou/tools）
  - `settings.*` / `account.*` / `store.*` / `deviceAccess.*` / `voice.*` / `attachments.*`
  - `error.*`（按 `ErrorSurface.layer/code` 的稳定 key）
- 对应的 Desktop key 示例：`notifications.native.*`（`zh.ts:363-383`）、`assistant.approval.*`（`zh_approval.ts`）、`assistant.clarify.*`（`zh_clarify.ts`）、`errorCodes.*`（`zh_error_codes.ts`）、`settings.*`、`common.*`。**不要直接把 Desktop key 原样当 iOS key**（会带 `assistant/` 等 Web 结构）；建映射表。
- 动态/服务端 key：只对“静态 UI 标签”用 String Catalog；agent 名、会话标题、工具名、模型名、文件路径、错误详情、`::nextsteps`/`::followups` 指令等是数据/协议，不翻译。未知错误码显示服务端原文 + 折叠详情。

### 6.3 占位符/复数

- 统一 Apple 格式：`%lld`（整数）、`%@`（字符串）、`%.1f`（小数）、`%1$@`（换序）；不要用 JS 的 `${count}` 或 pack 的 `{0}`。
- String Catalog plural variation：`en` 用 `one/other`；`zh-Hans` 用 `other`（中文无复数变化）。例如：
  - `chat.queue.count`：en `%lld queued`（one/other）；zh-Hans `%lld 条排队`
  - `notif.subagent.count`：en `%lld sub-agent finished`；zh-Hans `%lld 个子智能体已完成`
- 不要拼接 `"已批准" + name`；用 `%@`/`%1$@` 整句模板（Desktop 的 `approvalTitleNamed` 就是整句模板，可直接借鉴）。
- 日期/时间/字节：用 `Date.FormatStyle` / `RelativeDateTimeFormatter` / `ByteCountFormatStyle`，跟随 locale；不要用 Desktop 的 `count =>` 字符串拼接。
- 中文标点：建议全角；中英/数字间统一空格；代码/URL/ID 保持 ASCII；省略号用 `…`。字符串长度按中文/英文分别做截图测试。

### 6.4 语言选择与回退

- iOS 首选：跟随系统 Preferred Languages；提供 App 内“语言”选择（若产品需要），持久化；默认英语；缺失回落 English（`CFBundleDevelopmentRegion=en`）。**不要读/写服务端 `display.language` 来驱动 App UI**；服务端语言是服务端生成文案（审批提示/通知静态句）的语言。
- 系统语言到服务端 locale 的映射：`zh-Hans`→`zh`、`zh-Hant`→`zh-hant`、`en`→`en`；若 App 内选择与服务端不同，分别保存，不互相覆盖。
- 服务端/推送语言：
  - **E2E 推送**：payload 加密，relay 不能翻译。推荐 payload 带 `message_key + args + category`，由 Notification Service Extension 解密后用 App 的 String Catalog 生成标题/正文；或主机保存设备 locale 并在加密前本地化。不要发送英文明文预览（文档 `[M]` 已要求 E2E/无内容 fallback）。
  - **服务端静态消息**：`display.language=zh` 只覆盖少量 core 静态串；不能假设错误/工具输出/LLM 回复会中文；错误码由 App 映射，未知显示原文。
  - **不要扩展 `surface:'desktop'` 给 iOS**：`LocaleSurface` 只有 `core|tui|desktop`（`gateway-contract.generated.ts:2200`）；若产品希望服务端下发移动端文案，需要新增 `mobile` surface（契约/生成器/语言包都要改，跨团队），不建议作为首版前置。
- **App Store 元数据**：`zh-Hans` 本地化（名称/副标题/关键词/描述/更新说明/截图说明）；不伪造官方截图；注意 CN 区不可售（M1），中文用户需非 CN Apple ID。

## 7. 校验工具思路（可移植官方做法）

- **从 source 已做的**：
  - Desktop `catalog-completeness.test.ts` 检查 bundled 完整性；`backend-packs.test.ts` 检查 `i18n.languages`/`i18n.catalog`、未知 method 容错；`registry.test.ts` 检查合并/覆盖/plugin/backend 层、locale alias、RTL；`zh.ts` 的类型约束 `TranslationOverrides` 让未知 key 编译失败。
  - Shared `i18n.test.ts` 覆盖 `mergeTranslations`/`adaptStringOverrides`/`unflattenMessages`/`flattenMessageKeys`。
- **M3 的 iOS 检查（Python/CI）**：
  1. 解析 `.xcstrings` JSON：每个 key 有 `zh-Hans`；`state` 为 `translated`；无 `stale`/`needs_review`；`shouldTranslate=false` 白名单之外同值英文报警。
  2. 占位符/plural 与 en 完全一致；`%lld`/`%@`/`%1$@` 集合；en plural 的 `one/other` 与 zh-Hans `other`；禁止 `{0}`/`${}` 残留。
  3. 术语 lint：`代理`（用于 agent）、`提供方`、`批准`/`审批` 混用、`聊天`/`对话` 混用、`子代理`、`排程` 等；按冻结表 fail/warn；保留英文 token 检查（Hermes/Nous/MCP/API key/model IDs）。
  4. 目标覆盖：主 App、Widget/Live Activity、Share Extension、App Intents、Notification Service、InfoPlist 都有 `zh-Hans`；漏 target 报警。
  5. 源码扫描：`Text("...")` 未进 catalog、`Text(verbatim:)` 用于 UI 文案、字符串拼接、硬编码 `"min"/"MB"`、状态判断用英文文案。
  6. 真机：系统语言切简体中文 + 非 CN Apple ID；截图测试；Dynamic Type；VoiceOver；锁屏/Live Activity/通知/Siri/权限弹窗；服务端 `display.language=zh` 时看审批/通知静态句。
- **翻译资产复用**：从 `web/src/i18n/zh.ts`/`apps/desktop/src/i18n/zh*.ts` 抽取 key→译文，做术语归一后导入 String Catalog；**函数/模板要手工改写成 Apple 格式**，不能自动搬运；`zh.ts` 里大量 `assistant`/`redesign`/Web 专用 key 需要按 iOS 实际 UI 筛选。

## 8. M3 建议（本地化）

- 先冻结术语（第 5 节），再写 key；每个 target 的 `.xcstrings` 用 en 源 + zh-Hans。
- 主 App 至少覆盖：连接/登录、会话列表/会话、composer/队列/停止、工具状态、审批/追问、错误（按 `ErrorSurface`）、设置、通知、隐私/Face ID、设备访问权限、账户/订阅。
- 通知/推送/实时活动独立 target 的资源必须单独过 lint；服务端推送契约使用 key+args 或主机按设备 locale 加密前生成，绝不发明文英文正文。
- 不把 `display.language` 当 App UI 语言；不把 `surface:'desktop'` 包当 iOS 资源；不改官方截图/品牌资产。
- 若要“全中文深度”，把审批/错误/工具动词的服务端静态文案也纳入 `locales/zh.yaml`/`i18n.catalog` 验证（M1 `[LANG]`），但要在报告里写明“LLM 回复/工具输出不保证中文”。
