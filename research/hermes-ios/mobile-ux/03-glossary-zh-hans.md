# 简体中文术语表种子 + 汉化资源层方案（移动端）

- 适用：官方 Hermes Mobile iOS 客户端（及未来 Android/共享文案）；服务端推送/通知文案可共用术语，但**资源层不同**。
- 现状（截至 2026-12-25）：
  - App Store 公开元数据 `languageCodesISO2A = ['EN']`，页面 Languages = English。
  - 公开 Issue #148341（open）称移动端无 i18n：Settings 只有 Look & Feel / Chat / Behavior / About，**没有 Language**；#171322 称移动端没有 zh-Hans/zh-Hant。
  - 官方 Language Packs 文档 `[LANG]` 覆盖 Python 侧（CLI 审批/网关回复/工具动词）、TUI、Desktop，**未提 Mobile**；服务端 `display.language` 支持 `zh` / `zh-hant` 等 17 种。
  - 结论：**移动端汉化必须新增 App 自身本地化资源；不能只改服务端 `display.language`**。通知/推送若由服务端出文本，还要单独定语言契约，否则会出现“界面中文、通知英文”。

> 来源代号同 `01-feature-matrix.md` 文末索引：`[M]` Mobile 文档、`[AUTH]` Webapp Auth、`[AS]` App Store、`[IT]` iTunes Lookup、`[TOOLS]`/`[TREF]` 手机访问工具、`[LANG]` Language Packs、`[CONFIG]` Configuration、`[SESS]` Sessions、`[DESKTOP]` Desktop、`[REL-x]` Release、`[GH-编号]` 公开 Issue。

- 标 **[建议]** 的译法为种子方案，需产品/母语审校确认后冻结；标 **[保留]** 的不要翻译；标 **[待确认]** 的需结合真机字符串再定。

## 0. Locale 映射（先统一，避免三套 id 打架）

| 场景 | 简体 | 繁体 | 说明 |
|---|---|---|---|
| Apple / Xcode / String Catalog / App Store | `zh-Hans` | `zh-Hant` | 大小写敏感；`zh-Hans` 是简体中文的标准 BCP-47 写法 |
| Hermes 服务端 `display.language` | `zh` | `zh-hant` | 官方配置值；`[CONFIG]` 列出的 bundled 值 |
| 语言包插件 `provides_locales` | `zh` 或 `zh-hans`（按现有包） | `zh-hant` | 文档示例用 `pl`、`zh-hant`；**不要混用**；与实现单元对齐 |
| 推送/通知语言偏好 | 建议存 `zh-Hans`/`zh-Hant`/`en`，发送时映射 | 同左 | 若主机端本地化，需要每设备/每实例的语言偏好；若手机端本地化，payload 带 key+args |

**规则**：App 内一律用 `zh-Hans`；调服务端 `display.language` 时映射成 `zh`；不要直接把 `zh-Hans` 传给只认 `zh` 的服务端。反之亦然。App Store 元数据用 `zh-Hans`。

## 1. 核心产品/导航术语

| English | 简体中文（建议） | 备注 / 禁用 |
|---|---|---|
| Hermes, Hermes Agent | [保留] `Hermes` / `Hermes Agent` | 产品名；不译“赫尔墨斯” |
| Hermes Mobile / Hermes Desktop / Hermes Cloud | [保留] | 产品名；可写“Hermes 移动端/桌面端/云”仅在解释性文本，UI 标签保留品牌 |
| Nous, Nous Research, Nous Portal | [保留] | 品牌/账户体系；不译 |
| Agent | 智能体 | 不用“代理”（proxy/agent 混义）；产品名 `Hermes Agent` 保留 |
| Bot / Bots | 智能体（旧版 Bots 页签可保留 `Bots` + 中文副标题） | 不用“机器人”指 Hermes agent；群聊成员也是智能体 |
| Agent roster / Agents view | 智能体列表 / 智能体 | “名单/花名册”太口语 |
| Group chat | 群聊 | 不用“群房间/房间” |
| Chat / Chats | 对话 / 对话列表 | 不用“聊天”作为导航标签（可用“聊天”作动词/说明） |
| Session | 会话 | 不用“会议/场次”；会话 ID `session_id` 保留 |
| Bot Chat | 智能体会话 | 指每个 agent 的 canonical Bot Chat；保留英文括注一次 |
| Turn | 轮次 | 不用“回合”（游戏感）；`turn_id` 保留 |
| Message | 消息 | |
| Reply | 回复 | |
| Composer | 输入框 | 不用“作曲器/编排器” |
| Draft | 草稿 | |
| Transcript | 对话记录 | 不用“转录”（与语音转写冲突） |
| Session list | 会话列表 | |
| Project | 项目 | `projects` 协议字段保留 |
| Workspace | 工作区 | |
| Folder | 文件夹 | |
| Pin / Pinned | 固定 / 已固定 | 不用“置顶”如果系统语义是 pin；若 UI 用 top 可用“置顶” |
| Archive | 归档 | |
| Unread | 未读 | |
| Needs you | 需要你处理 | 与“Working/处理中”分开 |
| Working | 处理中 / 正在工作 | 不用“工作中”与 agent 名连着读 |
| Thinking | 思考中 | 不用“沉思/ Cogitating”直译 |
| Queued | 排队中 | |
| Steer | 引导 | 不用“驾驶/转向”；`busy_input_mode=steer` 保留 |
| Interrupt | 打断 | |
| Stop | 停止 | |
| Cancel | 取消 | |
| Retry | 重试 | |
| Send | 发送 | |
| Listen / Read aloud | 朗读 | 若只是播放语音消息用“播放”；#175398 的 Listen=朗读 |
| Copy | 复制 | |
| React | 表情回应 | |
| Branch | 分支 | 会话分支；不译“树枝” |
| Regenerate | 重新生成 | |
| Edit | 编辑 | |
| Quote | 引用 | |
| Share | 分享 | |
| Settings | 设置 | |
| Notifications | 通知 | |
| Inbox | 收件箱 | |
| Notification tray | 通知中心 | 与系统“通知中心”同名时注意上下文；可写“通知列表” |
| Automations | 自动化 | |
| Routines | 例行任务 | 官方 `routines` 是定时任务的产品名；不用“例程/常规” |
| Scheduled tasks / Cron | 定时任务 | “Cron”只在技术语境保留 |
| Kanban | 看板 | |
| Board | 看板 | |
| Artifact | 产物 | 也可“产物文件”；不译“工件” |
| Deliverable | 交付物 | |
| Preview | 预览 | |
| Memory | 记忆 | |
| Memory provider | 记忆服务商 | |
| Skill | 技能 | |
| Plugin | 插件 | |
| MCP / MCP server | [保留] `MCP` / `MCP 服务器` | 不译“模型上下文协议”作为 UI 标签；解释文本可写全称 |
| API key | API 密钥 | 不用“API 钥匙” |
| Provider | 服务商 | 模型服务商；不用“提供商/供应商”混用 |
| Model | 模型 | |
| Reasoning effort | 推理强度 | 不用“推理努力” |
| Capability / Tool | 能力 / 工具 | |
| Tool call | 工具调用 | |
| Toolset | 工具集 | |
| Profile | 配置档案 | 指 agent 的独立 home；若 UI 已把 agent 当“智能体”，优先用“智能体”；协议字段 `profile` 保留 |
| Gateway | 网关 | |
| Host | 主机 | |
| Machine | 机器 | 官方 Machines 页可译“机器” |
| Instance | 实例 | |
| Server | 服务器 | |
| Self-hosted | 自建 | 不用“自托管”与“自建”混用；统一“自建” |
| Cloud | 云端 | Hermes Cloud 保留品牌 |
| Connection / Connections | 连接 / 连接 | App 的 Connections 页（Notion/Slack 等）可译“连接”或“应用连接”；与“服务器连接”区分 |
| Integrations | 集成 | |
| Device Access | 设备访问 | |
| Device | 设备 | |
| Pair / Paired | 配对 / 已配对 | |
| Pairing | 配对 | |
| Unpair | 解除配对 | |
| Account | 账户 | Apple 简中规范用“账户” |
| Subscription | 订阅 | |
| Plan | 套餐 | Plus/Super/Ultra 保留套餐名 |
| Credits | 额度 | 不用“积分”（points 才用积分） |
| Pay-as-you-go | 按量付费 | |
| Credit packs | 额度包 | |
| Purchase / Restore Purchases | 购买 / 恢复购买 | Apple 官方“恢复购买” |
| Sign in / Sign out | 登录 / 退出登录 | 不用“登入/登出”（地区差异；Apple 简中用登录） |
| Switch account | 切换账户 | |
| Delete Account | 删除账户 | |
| Privacy Mode | 隐私模式 | |
| Terms of Service | 服务条款 | |
| Privacy Policy | 隐私政策 | |
| About | 关于 | |
| Look & Feel | 外观 | 公开 Issue #148341 的 Settings 分区；也可“外观与风格” |
| Behavior | 行为 | |
| Appearance | 外观 | 与 Look & Feel 区分；若同页，Look & Feel 可作“外观与风格” |
| Canvas | 画布 | #148341 提到 canvas；若指背景/画布 |
| Font | 字体 | |
| Language | 语言 | 移动端当前无此设置（#148341） |

## 2. 状态、动作、错误

| English | 简体中文（建议） | 备注 |
|---|---|---|
| Connected | 已连接 | |
| Connecting | 正在连接 | |
| Reconnecting | 正在重新连接 | 不要无限转圈；超时给错误 |
| Disconnected | 已断开 | |
| Offline | 离线 | |
| Online | 在线 | |
| Unavailable | 不可用 | |
| Running | 运行中 | |
| Starting | 正在启动 | |
| Stopped | 已停止 | |
| Completed / Done | 已完成 | |
| Failed | 失败 | |
| Cancelled | 已取消 | |
| Pending | 等待中 | |
| Waiting for approval | 等待你的审批 | 必须明确“需要你”，不是普通运行中 |
| Waiting for your answer | 等待你的回答 | clarify |
| Not delivered | 未送达 | #175048 的 `Not delivered · Retry` → `未送达 · 重试` |
| Delivered | 已送达 | |
| Sent | 已发送 | 与“已送达”区分 |
| Sending | 正在发送 | |
| Retry | 重试 | |
| Queued | 排队中 | |
| Steered | 已引导 | 如果 UI 表达“已插入当前轮次”可用“已引导” |
| Interrupted | 已打断 | |
| Timed out | 已超时 | |
| Permission denied | 权限被拒绝 | |
| Checking... | 正在检查… | 用中文省略号“…”；不要永远停在 Checking |
| Up to date | 已是最新 | 插件/App 版本 |
| Update available | 有可用更新 | |
| Repair | 修复 | |
| Sign in expired | 登录已过期 | 不要直接显示英文 401 |
| Not paired | 未配对 | |
| Paired on this device. | 已在此设备上配对。 | `[M]` 原文 |
| This device | 此设备 | 状态卡标签 |
| Plugin | 插件 | |
| Server platform | 服务器平台 | |
| Gateway status | 网关状态 | |
| Send Test | 发送测试 | |
| Set up notifications | 设置通知 | |
| Notify Me About | 通知内容 / 通知我关于 | 建议“通知内容”更短；也可“通知我关于”但略生硬 |
| Agent Replies | 智能体回复 | |
| Approvals & Questions | 审批与提问 | 不用“批准与问题” |
| Automations & Deliveries | 自动化与投递 | “投递记录/投递” |
| Gateway Status | 网关状态 | |
| Message Sources | 消息来源 | |
| Desktop Messages | 桌面端消息 | |
| Always | 始终 | |
| Only when I'm away | 仅在我离开时 | 也可“仅在我离开电脑时”；按钮/开关注意长度 |
| Never | 从不 | |
| Sub-agent Completions | 子智能体完成 | 也可“子智能体完成通知” |
| Notifications off | 通知已关闭 | |
| Mute notifications | 静音通知 | |
| Background | 后台 | |
| Foreground | 前台 | |
| Lock Screen | 锁定屏幕 | Apple 官方简中；口语“锁屏”可用于说明 |
| Dynamic Island | 灵动岛 | Apple 官方 |
| Live Activity | 实时活动 | Apple 官方 |
| Action Button | 操作按钮 | Apple 官方 |
| Control Center | 控制中心 | Apple 官方 |
| Shortcuts | 快捷指令 | Apple 官方 |
| Siri | [保留] Siri | |
| Face ID | [保留] Face ID | 不用“面容 ID”（Apple 简中官方是“面容 ID”；但品牌功能名 Face ID 保留更稳；见下方规则） |
| Focus | 专注模式 | |
| Notification | 通知 | |
| Push notification | 推送通知 | |

> **Face ID 规则 [待确认]**：Apple 简体中文官方把 Face ID 写作“面容 ID”，但 App 文案常保留 `Face ID`。建议保留 `Face ID`（与 App Store 英文品牌一致），系统权限弹窗由 iOS 自动本地化。若产品要求全中文化，可统一用“面容 ID”，不要混用。

## 3. 语音、媒体、设备访问

| English | 简体中文（建议） | 备注 |
|---|---|---|
| Live voice | 实时语音 | 不用“现场语音/直播语音” |
| Voice message / Voice note | 语音消息 | 统一“语音消息” |
| Dictation | 听写 | Apple 简中“听写”；也可在按钮上用“语音输入” |
| Voice input | 语音输入 | |
| Speech to Text (STT) | 语音转文字 | 设置项可写“语音转文字（STT）” |
| Text to Speech (TTS) | 文字转语音 | 设置项可写“文字转语音（TTS）” |
| Transcription | 转写 | 名词；动词“转写” |
| Transcribe | 转写 | |
| On-device | 设备端 | |
| Engine | 引擎 | |
| Listen | 朗读 | 与 Read aloud 统一 |
| Read aloud | 朗读 | |
| Read replies aloud | 朗读回复 | |
| Play | 播放 | |
| Pause | 暂停 | |
| Resume | 继续 | 录音/播放；与“恢复”区分 |
| Record | 录制 | |
| Recording | 录音 | |
| Microphone | 麦克风 | |
| Speaker | 扬声器 | |
| Audio | 音频 | |
| Photo | 照片 | |
| Camera | 相机 | |
| Photo Library | 照片图库 | Apple 官方 |
| Video | 视频 | |
| File | 文件 | |
| Attachment | 附件 | |
| Upload | 上传 | |
| Download | 下载 | |
| Share Sheet | 分享表单 | Apple 官方 |
| Share Extension | 分享扩展 | |
| Paste | 粘贴 | |
| Clipboard | 剪贴板 | |
| Calendar | 日历 | |
| Reminders | 提醒事项 | Apple 官方 |
| Health | 健康 | |
| Contacts | 通讯录 | |
| Location | 位置 | |
| Alarms | 闹钟 | |
| Timers | 计时器 | |
| Grant | 授权 | 名词/动词；权限 grant |
| Revoke | 撤销 | |
| Permission | 权限 | |
| Allow once | 允许一次 | |
| Always allow | 始终允许 | |
| Deny | 拒绝 | |
| Approve | 批准 | 审批按钮可用“允许/批准”；与 Allow 区分见下 |
| Approval | 审批 | |
| Clarify | 追问 | 工具名 `clarify` 保留；UI 卡可写“需要你确认/追问” |
| Question | 问题 | |

> **Allow vs Approve**：审批卡按钮建议用“允许一次/始终允许/拒绝”（对应 Allow once / Always allow / Deny）；描述/状态用“审批”。不要在按钮上用“批准一次”，避免与“批准计划”混淆。

## 4. 保留英文清单（不翻译）

**协议/字段/内部标识符**
- `session_id`, `turn_id`, `message_id`, `client_message_id`, `profile`, `source`, `runtime_protocol`, `authority_epoch`, `model`, `provider`, `tool`, `tool_call_id`, `input_audio.mute`, `prompt.submit`, `session.resume`, `model.options`, `commands.catalog`, `approval.pending`, `deliver:inbox`, `deliver:bot-chat`, `source=mobile`, `busy_input_mode`, `steer` / `queue` / `interrupt`（配置值）, `display.language`, `webapp.host`, `webapp.public_url`, `trusted_proxies`, `ws_orphan_activity_stale_s`。
- 错误码/HTTP 状态：`409 client_upgrade_required`, `4001`, `401/403/404/409/429/5xx`, `invalid_grant`, `profile_scope_mismatch`, `ticket_unavailable`。
- 状态/事件名：`thinking`, `working`, `tool_start`, `tool_end`, `clarify`, `approval`, `delivery`, `reply`, `turn_error`, `credits`, `system`。
- Token 前缀：`hmb_`, `hdk_`, `acg_`（仅日志/调试，不在 UI 展示）。

**命令/代码/路径**
- `/reload mcp`, `/compress`, `/stop`, `/new`, `/title`, `/resume`, `/handoff`, `/loop`, `hermes gateway`, `hermes webapp`, `hermes logs`, `hermes plugins`, `hermes update`, `sudo`。
- 文件/目录：`state.db`, `config.yaml`, `.env`, `auth.json`, `SOUL.md`, `MEMORY.md`, `USER.md`, `AGENTS.md`, `SKILL.md`, `~/.hermes/`, `~/.hermes/logs/`, `~/.hermes/profiles/<name>/`。
- 代码：工具名（`terminal`, `read_file`, `web_search`, `session_search`, `delegate_task`, `clarify`, `text_to_speech`, `image_generate`, `vision_analyze`, `cronjob_manage`, `manage_connections`, `mobile_*` 16 个）、MCP 工具名、模型 ID、provider ID、插件名、包名。

**技术/品牌名**
- `Hermes`, `Hermes Agent`, `Hermes Mobile`, `Hermes Desktop`, `Hermes Cloud`, `Nous`, `Nous Research`, `Nous Portal`, `Hermes Portal`（如出现）, `OpenRouter`, `Anthropic`, `OpenAI`, `ChatGPT`, `Claude`, `xAI`, `Gemini`, `DeepSeek`, `Ollama`, `Notion`, `Slack`, `Asana`, `Canva`, `Shopify`, `Discord`, `SendGrid`, `Tailscale`, `Tailscale Serve`, `Cloudflare Tunnel`, `Cloudflare Access`, `Caddy`, `nginx`, `Traefik`, `Authelia`, `Keycloak`, `Authentik`, `OAuth`, `OIDC`, `PKCE`, `JWT`, `API`, `URL`, `HTTPS`, `HTTP`, `TLS`, `SSE`, `WebSocket`, `JSON`, `YAML`, `SQLite`, `FTS5`, `APNs`, `AES-256-GCM`, `Face ID`, `Siri`, `MCP`, `Kanban`.
- 模型名/套餐名：`GPT-6.3 Astra`, `Claude`, `Gemini`, `DeepSeek V4.1 Flash`, `Plus`, `Super`, `Ultra`, `Mixture of Agents` 等，一律保留；不要音译/改写。
- 示例文本/代码/命令/URL/文件路径原样显示；不要翻译代码块内的语言标签（可保留 `swift`、`python`）。
- 协议/日志/诊断信息：原始错误码保留，附中文解释；不要把 `Bearer`、`Authorization`、`Cookie`、`token` 等翻译成中文。

**可以本地化但需保持品牌的地方**
- “Hermes Cloud”在说明句里可写“Hermes 云端”，但产品名/按钮保留 `Hermes Cloud`；不要写成“赫耳墨斯云”。
- “MCP 服务器”可中英混排；不要写成“模型上下文协议服务器”作为标签。

## 5. 产品名/模型名规则

1. **产品名不译**：Hermes、Hermes Agent、Hermes Mobile、Hermes Desktop、Hermes Cloud、Nous、Nous Portal、Nous Research。中文句子里与产品名之间留空格（如“连接 Hermes Cloud”）。
2. **模型名/服务商名不译**：保留官方大小写与版本号；不要让翻译记忆把 `GPT-6.3 Astra` 改成“GPT 6.3 阿斯特拉”。模型名放在 UI 中不截断到不可区分（#147319 提到 Android 变体同名/截断）。
3. **Agent 是通用名词**：小写 agent = 智能体；`Hermes Agent` = 产品名保留。不要写“Hermes 代理”。
4. **工具名是标识符**：`terminal`、`read_file` 等保留；可在旁边加中文说明（如“运行命令（terminal）”），但不要替换成不可搜索的中文。
5. **Profile 名/agent 名/会话标题是用户数据**：不翻译、不本地化、不音译；即使叫“default”“Main”也原样显示。
6. **App Store 元数据**：App 名称可保留英文品牌 + 中文副标题（按 App Store Connect 限制）；不伪造官方截图；简体中文元数据覆盖描述/关键词/截图说明。注意：CN 区不可售；zh-Hans 元数据主要服务非 CN Apple ID 的中文用户。

## 6. 应用 UI 字符串类别与硬编码/回退风险

### 6.1 字符串类别

| 类别 | 例子（来自公开文档/Issue/截图/界面文案） | 资源位置 | 风险 |
|---|---|---|---|
| 导航/Tab/标题 | Chat, Agents, Machines, Connections, Providers, Settings, Notifications, Inbox, Automations, Kanban, Work | App 主 target | 长英文/中文截断；tab 标题与页面标题不一致 |
| 连接/登录 | Connect to a Self-Hosted Server, Direct, Method, Browser, Connect, Switch account, Sign in, URL 提示 | 主 target + OAuth 网页 | 网页 OAuth/Portal 由服务端控制，非 App 资源；错误来自服务端可能是英文 |
| 会话/消息状态 | Working, Thinking, Queued, Not delivered, Retry, Stop, Send, Listen, Copy, React, Branch, Retry | 主 target + 模型/服务端状态映射 | 状态字符串可能来自服务端；不能用英文判断逻辑 |
| 通知/推送 | Agent Replies, Approvals & Questions, Automations & Deliveries, Gateway Status, Desktop Messages, Only when I'm away, Send Test, Paired on this device., This device, Plugin, Server platform, Up to date, Checking... | App + 推送 payload + Notification Service Extension | **最容易半汉化**：payload 可能是服务端英文；E2E 加密后 relay 不能翻译；锁屏预览可能是服务端拼的 |
| 实时活动/Widget | Working, agents, Thinking, 0 tools, counts/times | Widget Extension 独立 bundle | Widget 扩展常漏资源；Live Activity 属性可能由主 App 传英文；App 名/头像不译 |
| 审批/追问/安全输入 | Allow once, Always allow, Deny, Waiting for approval, Password needed, sudo password, API key | 主 target + 服务端卡片 | 命令/工具名保留英文；密码遮罩提示必须本地化；服务端推送标题可能英文 |
| 语音 | Live voice, Voice message, Dictation, Listen, Read aloud, Your turn, Mute, Recording | 主 target + 音频扩展（若有） | 状态词来自语音引擎/服务端；中文听写标点/纠错另说 |
| 附件/分享 | Photo Library, Camera, Files, Share, Paste, Upload, Download, attachment | 主 target + Share Extension | 系统分享表单由系统本地化；App 的 Share Extension 标题/描述要本地化 |
| 设备访问 | Calendar, Reminders, Health, Contacts, Location, Alarms, Timers, Grant, Revoke, per-agent | 主 target + InfoPlist | 权限说明（Info.plist）漏本地化会弹英文系统说明；健康/通讯录敏感文案要准确 |
| 设置/账户/商店 | Look & Feel, Chat, Behavior, About, Language, Subscription, Restore Purchases, Delete Account, Privacy Mode | 主 target | 设置项最多；StoreKit 系统弹窗由系统本地化，App 自己的套餐描述要本地化 |
| 错误/空状态 | Couldn't pair this instance, Connection timed out, HTTP 308, Not delivered, No sessions, No agents | 主 target + 服务端错误码映射 | 服务端错误原文英文；需错误码→中文映射，原始详情折叠显示 |
| 服务端生成内容 | agent 名、会话标题、工具名、模型名、插件 block、`::nextsteps`、`::followups`、artifact 文件名 | 不翻译（数据/协议） | 不要用正则把英文全量翻译；未知 block 降级为文本，保留原文 |
| 系统提供 | 通知权限、麦克风、相机、照片、日历、健康、Face ID、分享表单、Siri | 系统 + InfoPlist/App Intents | 系统弹窗自动本地化；App 提供的 usage description、Siri 短语、快捷指令名称需自己本地化 |

### 6.2 硬编码/回退风险清单

**客户端代码层**
- `Text("...")` / `Label("...", ...)` / `Button("...")` 直接字面量，未进入 String Catalog；SwiftUI 字符串插值 `\(...)` 可能生成不可翻译 key；`Text(verbatim:)` 故意跳过本地化（适合标识符，不适合 UI 文案）。
- `String(format: "Not delivered · %@", ...)` 或字符串拼接 `"已配对" + " " + "（此设备）"`；翻译后语序/标点错。
- `NSLocalizedString` / `String(localized:)` 的 key 不存在、拼错、或 `tableName`/`bundle` 指错；缺失时回退到 key 或开发语言。
- 英文复数硬编码 `"agent(s)"` / `"1 agent"`；中文虽无复数，但英文源需 String Catalog plural。
- 状态判断用英文文案比较（如 `if status == "Working"`）；应使用 enum/状态码，否则本地化后逻辑失效。
- 日期/时间/数字/字节大小硬编码单位（`"min"`, `"s"`, `"MB"`）；应用 `Date.FormatStyle` / `ByteCountFormatStyle` / `RelativeDateTimeFormatter`。
- 错误 `localizedDescription` 直接展示系统英文；服务端错误原文直接展示；需要错误码映射 + 折叠详情。
- 按钮/标签宽度按英文算死；中文/长英文截断；Dynamic Type 未测试。
- 只本地化主 App，漏掉 Widget/Live Activity、Share Extension、App Intents/Shortcuts、Notification Service Extension、InfoPlist。
- `Info.plist` 的 `NSCameraUsageDescription` / `NSMicrophoneUsageDescription` / `NSPhotoLibraryUsageDescription` / `NSFaceIDUsageDescription` / `NSCalendarUsageDescription` / `NSHealthShareUsageDescription` 等未本地化；中文权限弹窗里出现英文说明。
- Siri/快捷指令短语（`AppShortcut`）与 App Intents 标题/参数描述未本地化；系统中显示英文。
- `CFBundleDisplayName`/`CFBundleName` 与 App Store 名称不一致；中文名/副标题在系统设置里乱。
- 通知 payload 里 `category`/`action` 的按钮标题如果是客户端硬编码且没本地化；或者依赖服务端英文 title/body。
- 锁屏/实时活动 Widget 的 `Text` 用了主 App 的 Localizable 表（不同 bundle，取不到）；必须用扩展自己的表或共享框架。
- 资源文件放错 target；`KnownRegions` 未加 `zh-Hans`；String Catalog 未加入 target。
- 开发语言/回退：`CFBundleDevelopmentRegion` 设成非 `en` 导致英文缺失时回退错；或 `en` 缺失导致显示 key。
- 伪本地化/长文本未测试；中文全角标点与英文半角混用；数字与中文之间的空格不一致。
- 服务端 `display.language=zh` 只翻译少量静态消息；不要假设工具输出/错误/LLM 回复会中文；未知工具名/路径保留英文。

**服务端/推送/协议层**
- 推送正文在主机端加密前已拼成英文；手机端只解密不翻译 → 通知英文。**必须定契约**：payload 带 `message_key` + `args` + `locale`，由手机端（Notification Service Extension）本地化；或主机按设备语言偏好本地化后再加密。
- 推送类别/动作标题由服务端下发英文；APNs `title-loc-key` 机制在 E2E 加密下不能直接用（relay 看不到内容）；需要客户端映射。
- `system` / `gateway status` 等类别被 relay 过滤（#175343）或开关不生效（#174157）；本地化不能掩盖逻辑 bug。
- 服务端 `display.language` 只覆盖 CLI/网关的少量静态串；移动端不能依赖它做 UI 翻译；但可让它影响服务端生成的审批/通知静态文案（需验证）。
- OAuth/Portal/Webapp 页面语言由服务端/浏览器决定；App 内嵌登录页可能英文；不要承诺“全流程中文”。
- 工具名/block 指令（`::nextsteps`, `::followups`, `::preview`）是协议；不要翻译后破坏解析（#171433/#171349）。
- 服务端 `client_upgrade_required` 等错误需映射为中文并给出升级按钮；不要直接展示英文。

## 7. 资源层方案（String Catalog / Localizable.xcstrings）

### 7.1 目标结构（建议）

```
HermesMobile/
  Resources/
    Localizable.xcstrings        # 主 App（en 源，zh-Hans 目标）
    InfoPlist.xcstrings          # 权限/用途说明（或 InfoPlist.strings）
    AppShortcuts.xcstrings       # App Intents / Siri 短语（如使用 AppShortcuts）
  Targets/
    HermesLiveActivityExtension/
      Localizable.xcstrings      # Widget/Live Activity 独立 bundle
    HermesShareExtension/
      Localizable.xcstrings      # 分享扩展
    HermesIntents/
      Localizable.xcstrings      # 快捷指令/App Intents（若独立 target）
    HermesNotificationServiceExtension/
      Localizable.xcstrings      # 解密/本地化通知（若使用）
Shared/
  HermesLocalization/            # 可选：共享术语表/字符串常量/格式化 helper
```

- **每个 target 必须把自己的 `.xcstrings` 加入 Copy Bundle Resources**；不要假设主 App 的表对 Widget/Extension 可见（不同 bundle）。可以建共享 framework 的 `Bundle`/表，但需显式配置。
- 项目设置：`developmentRegion = en`；`knownRegions` 加 `en`, `zh-Hans`（后续 `zh-Hant`）；`SWIFT_EMIT_LOC_STRINGS = YES`（让编译器从 SwiftUI 字面量提取 key）；`Localization` 资源启用。
- String Catalog 的源语言选 English；每个 key 补齐 `zh-Hans` 的 `stringUnit`；`state` 标 `translated` 前需审校；不要用 `needs_review` 发布。
- 对外发布前：`zh-Hans` 覆盖率 100%（除明确 `shouldTranslate=false` 的标识符）；`en` 与 `zh-Hans` 的占位符/plural 完全一致。

### 7.2 Key 命名约定（建议）

- 语义 key，不用英文句子当 key（便于源文案修改不破坏翻译）：
  - `nav.chat`, `nav.agents`, `nav.machines`, `nav.settings`, `nav.notifications`, `nav.inbox`
  - `connect.welcome.title`, `connect.selfHosted.button`, `connect.direct.label`, `connect.method.browser`, `connect.error.timeout`
  - `chat.composer.placeholder`, `chat.status.working`, `chat.status.thinking`, `chat.status.queued`, `chat.status.notDelivered`, `chat.action.retry`, `chat.action.stop`
  - `tool.call.running`, `tool.call.failed`, `tool.call.awaitingApproval`
  - `notif.category.agentReplies`, `notif.category.approvalsQuestions`, `notif.category.automationsDeliveries`, `notif.category.gatewayStatus`
  - `notif.sources.desktopMessages`, `notif.sources.onlyWhenAway`, `notif.setup.button`, `notif.status.pairedOnDevice`, `notif.status.thisDevice`, `notif.status.plugin`, `notif.status.serverPlatform`, `notif.status.upToDate`, `notif.status.checking`
  - `liveActivity.working`, `liveActivity.tools.count`, `liveActivity.needsYou`
  - `deviceAccess.calendar.grant`, `deviceAccess.reminders.title`, `deviceAccess.health.title`
  - `account.switch`, `account.delete`, `account.delete.confirm`, `store.restorePurchases`
  - `error.network.offline`, `error.server.unreachable`, `error.auth.expired`, `error.version.upgradeRequired`, `error.permission.microphone`
  - `settings.lookFeel`, `settings.chat`, `settings.behavior`, `settings.about`, `settings.language`
- 若现有代码用英文原文作 key（`Text("Working")`），不要为了改名大改；可在 `.xcstrings` 中保留原 key，建立 `key → 术语` 映射。**新增**字符串用语义 key。
- 带动态参数：`chat.agents.working.count` = `%lld 个智能体正在工作`；英文 `%lld agent(s) working` 用 plural。不要拼 `"工作" + agent`。
- 标识符/工具名/模型名：`shouldTranslate = false` 或使用 `Text(verbatim:)`；不要放进可翻译目录。

### 7.3 占位符与复数

- 占位符统一 `%lld`（整数）、`%@`（字符串）、`%.1f`（小数）、`%1$@`（需要换序时）；中文语序变化时用 positional，不要依赖拼接。
- String Catalog 的 plural variation：
  - `en`: `one` = `%lld agent working`，`other` = `%lld agents working`。
  - `zh-Hans`: `other` = `%lld 个智能体正在工作`（中文无单复数差异，通常只填 other；若 Xcode 要求 one/other，保守填 same）。
- 英文源用 `agents` 而不是 `agent(s)`；避免人工拼接复数。
- 日期/相对时间/字节：`Date.FormatStyle`（中文“12月25日 03:00”）、`RelativeDateTimeFormatter`（“5 分钟前”）、`ByteCountFormatStyle`（“126 MB”）。不要硬编码 `"min"`。
- 数量/单位之间空格策略：中文与数字之间建议空格（“5 分钟前”）；英文按英文习惯。测试时看系统格式化结果。

### 7.4 服务端/推送语言契约（汉化成败关键）

**方案 A（推荐，E2E 友好）**：推送加密 payload 里带稳定 `message_key` + `args` + `category` + ids，不带展示文本；Notification Service Extension 解密后用 App 的 `Localizable.xcstrings` 生成标题/正文。优点：语言跟随手机；缺点：新增 key 需 App 更新（可结合 fallback 英文/服务端预翻译）。
**方案 B**：主机按设备语言偏好本地化后再加密；需要设备注册 locale（非敏感），主机用服务端 locale 资源（`locales/zh.yaml` 或 `hermes-mobile-app-connector` 自带词典）。优点：无需 App 更新；缺点：主机需维护 17 语言、设备切换语言要同步、E2E 下 relay 不能兜底。
**方案 C（兜底）**：未知 key/旧客户端显示服务端英文（或内容无关 alert），绝不要显示密钥/路径/正文。

- **不要**把服务端 `display.language` 当成移动端 UI 语言开关：它只影响服务端少量静态串；App 语言由 iOS 系统/App 资源决定。
- 建议在 App 设置里提供“通知语言：跟随系统/简体中文/English”（若产品允许），或在设备注册时上报 `locale`。注意隐私：只传语言，不传内容。
- 审批/追问/错误等**服务端生成**的文本：优先返回 `code` + `params`，App 映射中文；未知 code 显示服务端原文并折叠“详情”。
- Agent 回复/工具输出/代码/日志：不翻译（模型语言由提示词决定）；不要用机器翻译后处理。

### 7.5 App Store 元数据

- App Store Connect 增加 `zh-Hans` 本地化：App 名称（品牌 + 中文副标题，按长度限制）、副标题、关键词、描述、更新说明、截图文字（不要伪造真实界面；用真实截图 + 中文标注，需符合 Apple 规范；不修改官方截图内容）。
- 注意 App 本身在 CN 区不可售（官方 Mobile FAQ + `itunes lookup country=cn` 为 0）；zh-Hans 元数据面向非 CN Apple ID 的中文用户（HK/TW/SG/MY/US 等）。繁体用户另做 `zh-Hant`。
- 隐私标签/隐私政策不翻译品牌名；法律文本用官方中文版（若 Portal 提供）或专业翻译，不要机器直译。

## 8. 检查工具思路（低成本、可进 CI）

### 8.1 资源文件检查（Python，解析 `.xcstrings` JSON）

`.xcstrings` 是 JSON，可用 Python `json` 直接检查：

1. **缺失**：每个非 `shouldTranslate=false` 的 key 是否都有 `zh-Hans` 的 `stringUnit`/`variations`；缺则 fail。
2. **状态**：`zh-Hans` 的 `state` 是否为 `translated`；`needs_review`/`new` 报警；`extractionState=stale` 报警/清理。
3. **占位符**：源 en 与 zh-Hans 的 `%lld`/`%@`/`%.1f`/`%n$@` 集合一致；顺序变化必须有 positional。
4. **复数**：`en` 有 `plural` 时，`zh-Hans` 必须有 `other`（至少）；`one` 可填同值；检查 `%lld` 在 plural 各分支一致。
5. **空值/同值**：空字符串 fail；zh-Hans 与 en 完全相同的 key 列白名单（如 `Siri`, `MCP`, `API`, `Hermes` 等），其余报警为“可能未翻译”。
6. **术语**：对译文跑禁用词/推荐词表（如 `agent` 不应译成“代理”；`session` 不应译成“会议”；`routine` 不应译成“例程”）；检查保留英文 token（Hermes、Nous、MCP、API key 等）未被翻译/改写。
7. **标点/空格**：中文全角标点检查；中英之间空格策略；首尾空格；省略号 `…` vs `...`；引号。
8. **长度**：对按钮/标签 key 设软上限（如 16 个汉字/24 个字符），超过给 warning（不是硬 fail，防截断）。
9. **target 覆盖**：列出每个 target 的 `.xcstrings`；检查主 App/Widget/Share/Intents/InfoPlist 是否含 zh-Hans；漏 target 报警。

### 8.2 源码扫描（Swift）

- 用 `SwiftSyntax`/正则扫描：`Text("...")`、`Button("...")`、`Label("...")`、`String(localized:)`、`NSLocalizedString`；找出未进入 catalog 的字面量（可结合 Xcode `SWIFT_EMIT_LOC_STRINGS` 产出的 key 对比）。
- 扫描 `Text(verbatim:)` 白名单：仅允许标识符/工具名/模型名；UI 文案出现则 fail。
- 扫描字符串拼接：`"..." + variable`、`String(format: "..."` 中的自然语言；报警。
- 扫描 `NSLocalizedString` key 不在 catalog；`tableName`/`bundle` 是否指向当前 target。
- 扫描状态比较：`== "Working"` / `== "Not delivered"` 等英文文案比较 → fail（应使用 enum/状态码）。
- 扫描 `DateFormatter`/`NumberFormatter` 未设 locale；`"min"`/`"MB"` 等硬编码单位。
- 扫描 Info.plist 的 usage description key 是否在 `InfoPlist.xcstrings` 有 zh-Hans。
- 扫描 App Shortcuts/App Intents 的 title/description/phrases 是否本地化（`AppShortcuts.xcstrings` 或 `Localizable.xcstrings` 对应表）。

### 8.3 构建/CI 命令

- Xcode 导出/导入本地化：`xcodebuild -exportLocalizations -localizationPath <dir> -project <proj> -exportLanguage zh-Hans`（XLIFF）；翻译后可 `-importLocalizations` 回 `.xcstrings`；具体参数按 Xcode 版本核实。
- 让编译器提取 SwiftUI 字符串：Build Setting `SWIFT_EMIT_LOC_STRINGS = YES`；然后检查 `.xcstrings` 是否新增 key。
- 伪本地化：开启 `NSDoubleLocalizedStrings`/伪语言（如 `en-XA`）跑 UI 测试，检查截断/换行；中文可单独跑截图测试（最长文案）。
- 快照测试：主 App 每个关键屏 + 通知/Live Activity 文案（Widget 预览）+ 权限弹窗说明；至少覆盖 en / zh-Hans。
- 服务端 locale 检查：`hermes plugins validate <pack>`（`[LANG]`）；对比 `locales/en.yaml` 与 `zh.yaml` 的 key/占位符；检查 YAML 值纯文本、保留字。
- 推送 payload fixture：en/zh-Hans 各一份；断言不含明文私密内容；断言 key/args/placeholder 一致；断言锁屏不显示正文/操作。
- 真机冒烟：iPhone 语言切简体中文 + 非 CN Apple ID；检查 App 文案、系统权限说明、分享扩展、Siri/快捷指令、通知、Live Activity、App Store 元数据。

### 8.4 建议的 CI 门槛

- **阻断**：缺 zh-Hans；占位符不一致；空值；英文原文当作逻辑判断；`Text(verbatim:)` 用于 UI 文案；InfoPlist 权限说明缺中文。
- **警告**：`needs_review`/`stale`；同值未翻译；超长；术语禁用词；服务端 `display.language` 未配。
- **报告**：覆盖率（已翻译 keys/总 keys）、各 target 覆盖率、新增未翻译 key、术语命中。

## 9. 样例译文（en → zh-Hans，种子）

| English（来源） | 简体中文（建议） | 备注 |
|---|---|---|
| Connect to a Self-Hosted Server | 连接到自建服务器 | 欢迎页主按钮 |
| Direct | 直连 | 与 Cloud 相对 |
| Method | 连接方式 | 不要译成“方法” |
| Browser | 浏览器 | 登录方式 |
| Connect | 连接 | |
| Choose which agents you want available on your phone. | 选择要在手机上显示的智能体。 | 选择 agent 流程 |
| Settings | 设置 | |
| Notifications | 通知 | |
| Instances | 实例 | |
| Set up notifications | 设置通知 | |
| Paired on this device. | 已在此设备上配对。 | 官方文案 |
| THIS DEVICE: Paired | 此设备：已配对 | 状态卡；若标签固定，可“此设备” |
| PLUGIN: Up to date | 插件：已是最新 | |
| SERVER PLATFORM: Connected | 服务器平台：已连接 | |
| Notify Me About | 通知内容 | 若空间允许可用“通知我关于” |
| Agent Replies | 智能体回复 | |
| Approvals & Questions | 审批与提问 | |
| Automations & Deliveries | 自动化与投递 | |
| Gateway Status | 网关状态 | |
| Message Sources | 消息来源 | |
| Desktop Messages | 桌面端消息 | |
| Always | 始终 | |
| Only when I'm away | 仅在我离开时 | 可加“电脑”说明 |
| Never | 从不 | |
| Sub-agent Completions | 子智能体完成 | |
| Send Test | 发送测试 | |
| Checking... | 正在检查… | |
| Not delivered · Retry | 未送达 · 重试 | |
| Working | 处理中 | |
| Thinking | 思考中 | |
| Queued | 排队中 | |
| Stop | 停止 | |
| Send | 发送 | |
| Live voice | 实时语音 | |
| Voice message | 语音消息 | |
| Dictation | 听写 | |
| Listen | 朗读 | |
| Read aloud | 朗读 | |
| Photo Library | 照片图库 | |
| Camera | 相机 | |
| Share | 分享 | |
| Paste | 粘贴 | |
| Device Access | 设备访问 | |
| Calendar | 日历 | |
| Reminders | 提醒事项 | |
| Health | 健康 | |
| Contacts | 通讯录 | |
| Location | 位置 | |
| Alarms | 闹钟 | |
| Timers | 计时器 | |
| Live Activity | 实时活动 | |
| Dynamic Island | 灵动岛 | |
| Lock Screen | 锁定屏幕 | |
| Face ID | Face ID | 保留；系统弹窗由 iOS 本地化 |
| Switch account | 切换账户 | |
| Delete Account | 删除账户 | |
| Restore Purchases | 恢复购买 | |
| Subscription | 订阅 | |
| Plan | 套餐 | |
| Credits | 额度 | |
| Pay-as-you-go | 按量付费 | |
| Privacy Mode | 隐私模式 | |
| Look & Feel | 外观 | #148341 分区 |
| Chat | 对话 | 设置分区也可“对话” |
| Behavior | 行为 | |
| About | 关于 | |
| Language | 语言 | 当前移动端无此设置 |

## 10. 汉化验收清单（种子）

- [ ] 所有 target（主 App、Widget/Live Activity、Share Extension、App Intents、Notification Service Extension）都有 `zh-Hans` 资源并 100% 覆盖（除白名单）。
- [ ] 术语表冻结并入库；新增字符串走术语/禁用词检查；保留英文 token 不译。
- [ ] 占位符/复数/位置参数一致；日期/时间/数字/字节大小本地化。
- [ ] 通知/推送/实时活动/审批/错误在锁屏与 App 内均为中文（或按用户设置），且不泄露敏感内容。
- [ ] OAuth/Portal/Webapp 语言行为有明确说明，不承诺不可控页面全中文。
- [ ] App Store 元数据 zh-Hans 准备（名称/副标题/描述/关键词/截图说明），不伪造官方截图。
- [ ] 真机简体中文冒烟 + 截图 + 动态字体 + 长文案；CI 阻断项全绿。
- [ ] 第三方客户端的中文实现（#148341 提到 `Hy4ri/hermes-mobile`、`2winter-dev/iHermes`）仅作需求参考，不复制其代码/资源。
