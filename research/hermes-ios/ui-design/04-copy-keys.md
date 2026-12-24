# 04 · 文案与本地化键清单

- 产物：`copy-keys.json`（机读，739 个 key）与 `copy-keys.md`（人读表格）。
- 现状：`NexusCore/Package.swift` 与 `NexusHermesKit/Package.swift` 都声明 `defaultLocalization: "zh-Hans"`，但仓库**没有** `Localizable.xcstrings`/`Strings` 文件；现有 UI 全部硬编码中文。因此本清单是**新建** String Catalog 的种子，不是对已有 l10n 的改写。
- 术语基线：`/opt/data/nexus-hermeskit-research/mobile-ux/03-glossary-zh-hans.md`（M1-03）。本清单遵循：Agent=智能体、Sub-agent=子智能体、Session=会话、Chat=对话、Approval=审批、Allow=允许、Deny/Reject=拒绝、Provider=服务商、Cron/Automations=定时任务、Live voice=实时语音、Voice message=语音消息、Dictation=听写、Read aloud=朗读、Pair=配对、Live Activity=实时活动、Dynamic Island=灵动岛、Lock Screen=锁定屏幕、Face ID 保留、MCP 保留、Hermes 保留。
- 与 M2 `04-localization.md` 的关系：M2 记录官方 Desktop zh 存在“批准/审批”“提供方/服务商”“代理/智能体”混用；本清单**不沿用**这些混用，按 M1-03 统一。若产品决定采用 Desktop 的“Approve=批准（动作）”，需另加 `approval.approve*` 并全局评审（当前未加入）。
- 动态内容不翻译：会话标题、智能体/服务器名、模型名、工具名、文件路径、消息正文、工具参数/结果、错误详情、附件名、任务 ID、日期/数字/相对时间（用 `Date.FormatStyle`/`RelativeDateTimeFormatter`/`ByteCountFormatStyle`）。
- 占位符：`%@` 字符串、`%lld` 整数、`%.1f` 小数、`%1$@` 换序、`%%` 字面 `%`。`copy-keys.json` 的 `placeholders` 保留**出现次数**（如 `chat.usage` 有两个 `%lld`），供 String Catalog 校验；`plural` 目前全部 `false`（本清单未含英文复数变化；若后续加英文复数，需在 String Catalog 用 plural variation 并复查中文）。
- 文案键类别：`导航`、`标题`、`按钮`、`标签`、`状态`、`错误`、`权限`、`通知`、`空状态`、`帮助`、`占位符`、`无障碍`（覆盖任务要求的按钮/标题/状态/错误/权限/通知/空状态/帮助，另加导航/标签/占位符/无障碍）。
- 统计：导航 25、标题 16、按钮 86、标签 301、状态 96、错误 71、权限 18、通知 32、空状态 33、帮助 27、占位符 6、无障碍 28；共 739。

## 1. 使用方式（给 UI worker）

1. 新建 `NexusHermesKitUI/Sources/NexusHermesKitUI/Resources/Localizable.xcstrings`（base=en，目标=zh-Hans）；每个 key 的 `en` 用 JSON 的 `en`，`zh-Hans` 用 JSON 的 `zh-Hans`。
2. Swift 中通过 `L10n.string("key")`/`L10n.format("key", args)` 或 `Text("key")`（String Catalog key 查找）引用；不要用中文原文作 key；不要在 View 中硬编码中文。
3. 动态值用参数传入，不拼接：
   - `String(format: L10n.string("status.connection.reconnectingAttempt"), attempt, delay)` 或 `L10n.format("status.connection.reconnectingAttempt", attempt, delay)`；参数类型/顺序按 `placeholders`。
   - 日期/时间/字节大小用 Formatter，不要塞进 `%@` 让服务端/本地拼英文。
4. 多 target：主 App `Localizable.xcstrings`；Live Activity/Widget、Share Extension、App Intents、Notification Service Extension 各自放自己的 `Localizable.xcstrings`（不共享主 App 表）；`InfoPlist.xcstrings` 放相机/麦克风/照片/通知/Face ID/日历/健康等用途说明；`AppShortcuts.xcstrings` 放 Siri 短语（若实现 App Intents）。
5. 服务端/推送：E2E 推送不要发英文明文正文；用 `message_key + args + category` 由 Notification Service Extension 解密后本地化，或主机按设备 locale 加密前本地化。服务端 `display.language=zh` 只覆盖少量 core 静态串，不能作为 iOS 主 UI 语言。

## 2. 与现有硬编码的迁移

- 现有 `DesignSystem`/`SharedViews` 里有硬编码中文（`"重试"`、`"复制"`、`"未获取到"`、`"代码"`、`"附件"`、`"已中断"`、`"取消"` 等）。新 UI 用本清单 key；如果复用这些组件，应给它们加可本地化参数（`retryTitle`、`copyTitle`、`missingText`、`codeLabel`、`attachmentLabel`、`interruptedLabel`），不要把旧中文带进新 UI。
- 旧 `HermesChatView`/`DotView` 的中文文案（如“新会话”“正在连接…”“离线”）不直接复用；新 UI 用 `sessions.new.title`、`status.connection.connecting`、`status.network.offline` 等。
- 现有 `ChatMessageBubble`/`StreamingBubble` 的 `已中断`/`复制`/`附件` 等硬编码不适用于新 `ChatMessage` 模型；新 `HermesMessageRow` 用 `chat.interrupted`/`chat.copy`/`attachments.*`。

## 3. 关键术语与上下文对照

| 概念 | 本清单用词 | 示例 key |
|---|---|---|
| 审批（名词/流程） | 审批 | `approval.title`、`approval.pendingCount` |
| 允许（Allow） | 允许 | `approval.allowOnce`、`approval.allowSession`、`approval.alwaysAllow` |
| 拒绝（Deny/Reject） | 拒绝 | `approval.deny`、`approval.reject` |
| 智能体 / 子智能体 | 智能体 / 子智能体 | `nav.agents`、`notifications.category.subagentCompletions` |
| 服务商（Provider） | 服务商 | `models.provider`、`settings.providers` |
| 会话 / 对话 | 会话 / 对话 | `sessions.title`、`chat.title` |
| 定时任务（Cron/Automations） | 定时任务 | `automations.title`、`nav.automations` |
| 实时语音 / 语音消息 / 听写 / 朗读 | 实时语音 / 语音消息 / 听写 / 朗读 | `voice.live`、`voice.message.record`、`voice.dictation.start`、`voice.settings.readAloud` |
| 配对（Pair） | 配对 | `notifications.pair`、`notifications.paired` |
| 实时活动 / 灵动岛 / 锁定屏幕 | 实时活动 / 灵动岛 / 锁定屏幕 | `notifications.liveActivity.title`、`notifications.liveActivity.description` |
| 产品名/模型名/工具名/路径 | 保留原文 | `app.title`=Hermes；不翻译动态值 |

## 4. 未纳入/待确认的文案

- **App Store 元数据**（名称/副标题/关键词/截图说明）不在本清单；需单独 zh-Hans 本地化，不伪造官方截图。
- **服务端返回的审批/错误/通知文案**：本清单只覆盖客户端静态 UI；服务端 `display.language=zh` 的静态串需按 M1 `[LANG]`/M2 04 验证；未知服务端文本原样显示（不翻译）。
- **设备访问（Calendar/Health 等）**：M1 文档冲突未解决，未排 UI；若启用再补权限/授权文案。
- **账号/订阅/商店**：已预留 `account.*`/`about.*` 基础 key；真实商店/订阅页面需按 Portal/StoreKit 文案补。
- **复数/英文**：当前 key 以中文 UI 为目标；英文 base 为直译，未做英文复数变化；若发布英文版，需在 String Catalog 加 plural 并复查 `%lld` 单复数。
- **第三方品牌**：Notion/Slack/Asana/Canva 等连接器名保留；本清单未列连接器页面（P1 可选）。

## 5. 交付检查

- [ ] `copy-keys.json` 导入 String Catalog（en + zh-Hans）；key 无重复、无缺失。
- [ ] 占位符出现次数/类型与 `placeholders` 一致；`%lld` 用整数、`%@` 用字符串；`%%` 保留。
- [ ] 每个 target 的 `.xcstrings` 覆盖主 App/Widget/Share/Intents/Notification/InfoPlist。
- [ ] 代码扫描无硬编码中文/英文 UI 文案（除动态数据/测试）；`Text(verbatim:)` 只用于标识符。
- [ ] 真机简体中文冒烟：主 App、通知、锁屏/Live Activity、Siri/快捷指令、权限弹窗、分享扩展；服务端 `display.language=zh` 时看审批/通知静态句。
- [ ] 术语 lint：不出现“代理”（指 agent）、“提供方”（指 provider）、“批准/审批”混用（除非产品另行决定）、“子代理”、“聊天”与“对话”混用。
