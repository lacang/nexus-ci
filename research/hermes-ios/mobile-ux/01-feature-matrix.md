# 官方移动端功能矩阵初稿（iOS）

- 快照：2026-12-25；对象：官方 App **Hermes Agent by Nous Research**（App Store 美国区 id `6807440627`，版本 `1.0`，2026-12-16 上线）。
- 状态定义：**有** = 官方公开资料明确写出/直接展示；**部分** = 官方只覆盖一部分，或仅公开 Issue 佐证；**无** = 未找到官方公开证据（不代表 App 内没有）；**待验证** = 文档冲突或证据不足；**不存在?** = 官方文案称“不启用/尚无”。
- 证据代号（完整 URL 见文末“来源 URL 索引”）：
  `[M]` Mobile 文档；`[AUTH]` Webapp Authentication；`[AS]` App Store；`[IT]` iTunes Lookup；`[MOBILE]` 官方 `/mobile`；`[SESS]` Sessions；`[AGENTS]` Agents/bot-mode；`[SKILLS]`；`[MCP]`；`[PLUGINS]`；`[CRON]`；`[VOICE]`；`[TTS]`；`[VISION]`；`[TOOLS]`；`[TREF]`；`[LANG]`；`[SSH]`；`[CROSS]`；`[KANBAN]`；`[MEM]`；`[CONFIG]`；`[SEC]`；`[DESKTOP]`；`[REL-1.0.0/1.0.6/1.1.0]`；`[GH-编号]` 公开 Issue。

> 读法：**“有”只表示官方公开材料这样写，不等于真机行为已验证。** 公开 Issue 是用户反馈，不是官方缺陷清单；引用时保留编号和日期。

## A. 连接、登录、实例

| # | 能力项 | 结论 | 官方公开证据 | 依赖/前置条件 | 真机必验 |
|---|---|---|---|---|---|
| A1 | 多服务器并存，Cloud 与自建同列 | 有 | `[AS]`：“add Hermes Cloud machines and your own servers side by side, and every agent shows up in one list”；`[MOBILE]` 截图 alt“home server, PC, laptop, Hermes Cloud agent”；`[CROSS]` 为同一设计（Desktop） | 每个服务器可达 + 各自登录；Cloud 需订阅/额度 | 加 2 台自建 + 1 台 Cloud；同名 profile 是否都在主列表；切换后 session 是否串服（#171838、#172707） |
| A2 | 单个实例内多 agent 共用一个 Webapp 监听 | 有 | `[AUTH]`：一个 `:9120` listener 服务所有同机 agent；`[M]`：同一个 gateway 共享 sessions/memory/skills/routines | gateway 运行；耳麦/监听地址正确；agent 被该 gateway 服务 | 一个 tunnel 下切换 agent；非 launch profile（#168792）是否可用 |
| A3 | 自建连接方式：Tailscale Serve | 有 | `[M]` 步骤 3 Option A；`[AUTH]`；`[AS]` 提到 Tailscale | 手机装 Tailscale 并连接；`tailscale serve --bg 9120`；MagicDNS/HTTPS 证书 | 手机开 Tailscale 后 Direct 输入 `https://<machine>.<tailnet>.ts.net`（无端口）；关 VPN 的失败提示 |
| A4 | 自建连接方式：Cloudflare Tunnel | 有 | `[M]` 步骤 3 Option B；`[AUTH]` | 自有域名 + Cloudflare；named tunnel；不能叠 Cloudflare Access | 无 VPN 手机直连；回调地址稳定；Access 叠加时行为 |
| A5 | 自建连接方式：TLS 反向代理（Caddy/nginx/Traefik） | 有（服务端） | `[AUTH]`；`[M]` 提到“TLS-terminating reverse proxy”；`[M]` 排障 | 有效 TLS；`webapp.public_url`；`trusted_proxies` | 反向代理 + OAuth/OIDC 全链路；#174900（Caddy+Authelia 308/302）、#175200（Android）、#175253（OIDC redirect_uri） |
| A6 | 自建连接方式：SSH | 部分 | `[AS]`：“connect ... over home Wi-Fi, Tailscale, HTTPS or SSH”；`[SSH]` 文档索引描述为“Desktop or mobile SSH mode”的客户端契约；`[GH-175329]` 请求 Android 像 Desktop 一样支持 SSH（暗示 iOS 已有） | 主机 OpenSSH；`hermes gateway attach/tickets`；iOS 端 SSH 实现 | iOS 是否有 SSH 入口；host key/密钥管理（#173738 为 Android 请求）；断线重连 |
| A7 | 自建连接方式：家庭 Wi-Fi / 明文 LAN | 部分 | `[AS]` 提到 home Wi-Fi；`[AUTH]` 有 direct LAN（`0.0.0.0`）与 `--lan` 流程，但明确警告明文 HTTP 在浏览器侧失去安全上下文能力 | 同一局域网；`webapp.host: 0.0.0.0`；`hermes webapp register --lan` | 移动端是否接受 `http://<lan-ip>:9120`；是否提示不安全；与 Tailscale/公网二选一 |
| A8 | Hermes Cloud 一键托管 | 有 | `[M]` 开头 tip；`[AS]`：登录 Apple/Nous → 选套餐/额度 → 自动 spin up；`[MOBILE]` Nous Portal 卡片 | Nous 账户；付费套餐/额度；App Store IAP | 订阅/恢复购买/商店隐藏逻辑（有 web 订阅时隐藏）；Cloud 与自建并存；取消订阅后 Cloud 是否继续扣额度 |
| A9 | 登录方式：Nous Portal OAuth（推荐） | 有 | `[M]` 步骤 4；`[AUTH]`：`hermes auth add nous`、`hermes webapp register --public-url`；`[AS]` | Nous 账户；HTTPS 公网 URL；OAuth client 注册；回调地址 | Browser 方式自动切换；OAuth 回调“repeated /auth/callback”问题（#172526）；token 刷新（#171887）；锁屏/杀进程后重登 |
| A10 | 登录方式：Sign in with Apple | 有（Cloud 场景） | `[AS]`：“sign in with Apple or your Nous account”；`[M]` FAQ 提到 Apple Hide My Email 导致“两个 Nous 账户” | Apple ID；Cloud 账户 | 自建服务器是否可用 Apple 登录；与 Nous 账户邮箱不一致时的切换（`[M]` FAQ） |
| A11 | 登录方式：自建 OIDC | 有（服务端） | `[AUTH]` 完整 Keycloak/Authentik 示例；`[M]` 指向 `[AUTH]` | 外部 IdP；PKCE public client；`/auth/callback`；HTTPS | 移动端 native OIDC 授权；redirect_uri 编码（#175253）；refresh（#171662）；Caddy+Authelia（#174900/#175200） |
| A12 | 登录方式：deployment session token | 有（服务端） | `[AUTH]`；native bearer 隔离说明 | `HERMES_DASHBOARD_SESSION_TOKEN`；HTTPS | 移动端如何输入/保存 token；无交互登录体验 |
| A13 | 用户名/密码（basic） | 部分 | `[AUTH]` 明确不推荐、仅隔离/离线 LAN；`[SEC]` 安全模型；#171199 示例使用 password sign-in | `hermes webapp password`；scrypt/HMAC；仅 LAN | App 的 Method 是否提供 basic；明文 LAN 警示；改密码后所有会话失效 |
| A14 | 地址输入规则（无端口） | 有 | `[M]` 步骤 5/排障：输入 `https://<host>`，**不要 `:9120`** | 443 终止 HTTPS | 带端口是否被拒绝；末尾斜杠/大小写/路径；复制粘贴体验 |
| A15 | 首次连接引导：从欢迎页到选择 agent | 有 | `[M]` 步骤 5：Connect to a Self-Hosted Server → Direct → 输入地址 → Connect → Method 自动切 Browser → 登录 → 选择 agents | 见 A3/A4 | Method 自动切换是否可靠；agent 选择器为空/多实例；错误文案是否告诉用户“需要可达 gateway”（#173564） |
| A16 | 服务器切换/当前实例可见性 | 部分 | `[AS]` 多机同列；`[CROSS]`（Desktop）；#172707 已关闭（请求会话列表显示实例名）；#175740 请求首页显示连接状态（open） | 多连接配置 | 当前激活实例是否显著；会话列表是否标实例；断线时是否显示；切换成本 |
| A17 | 连接诊断/实例状态 | 部分 | `[M]` 步骤 6 通知状态卡（`THIS DEVICE: Paired`、`PLUGIN: Up to date`、`SERVER PLATFORM: Connected`）；`[M]` 排障清单；无独立诊断页说明 | connector 插件；通知权限；网关可达 | 状态卡是否实时；`Checking...` 卡住（#174580）；配对失败（#173161）；`/api/dashboard/plugins/hub` 超时 |
| A18 | 离线/弱网/重连 | 部分 | 服务端设计见 `[CONFIG]` 的 `ws_orphan_activity_stale_s`（客户端离线不杀健康 turn）；公开 Issue #148285（已关闭）、#174926、#151836、#160581 | 客户端 WebSocket 重连 + session.resume；服务端状态保留 | 飞行模式/切换 Wi-Fi↔蜂窝/锁屏 30 秒；是否显示“Reconnecting”；是否误报已发送；恢复后是否补齐消息 |
| A19 | token 过期/刷新/重登 | 部分 | `[AUTH]` native bearer + `/auth/native/refresh`；公开 Issue #171887（iOS 不调用 refresh）、#174926（resume 后显示 signed-out）、#171662（OIDC refresh 400） | Refresh token/回调；系统钥匙串 | 杀进程后重开；24 小时后；OIDC token 过期；重新登录是否丢会话 |
| A20 | 版本兼容/最小 App 版本 | 部分 | 公开 Issue #173966：约 25 个移动修复等待商店审核，旧 App 会遇 `409 client_upgrade_required`；#171553 提到 TestFlight 与 App Store 构建差异 | 服务端版本协商；App Store 审核周期 | 旧 App 连新 gateway 的提示/阻断；是否给出升级按钮；TestFlight 与商店版差异 |

## B. 智能体、群聊、会话

| # | 能力项 | 结论 | 官方公开证据 | 依赖/前置条件 | 真机必验 |
|---|---|---|---|---|---|
| B1 | 创建/管理多个智能体（名字、头像、技能、记忆） | 有 | `[AS]`：“Create more agents, each with its own name, picture, skills and memory”；`[MOBILE]` 截图“Your Machines”；`[AGENTS]`/`[PROFILES]` 定义 agent=独立 Hermes home | gateway 支持 profiles；头像上传；每 agent 独立配置/凭据 | 手机上新建 agent；传头像；技能/记忆/模型设置；隐藏/取消隐藏（#174076）；改名后同步 |
| B2 | 智能体列表 / Bots roster / 工作状态 | 有 | `[AS]`；`[AGENTS]`（Desktop/Web 的 Agents 视图）；公开 Issue 显示移动端有 Bots roster（#174478）、隐藏 agent（#174076） | 多 agent；gateway | 列表排序/未读/“Working”药丸是否真实；空闲仍显示 Working + 计时（#174478）；隐藏后能否恢复 |
| B3 | 群聊（多个智能体在一个群聊） | 有 | `[AS]`：“put several in one group chat”；`[AGENTS]` 群聊机制；公开 Issue #171519（成员跨 gateway 同名合并）、#171755（通知跳到隐藏 backing session）、#157389（触摸适配） | 2+ agents；群聊由 gateway/Desktop 驱动；跨机需 gateway 运行 | 手机上建群/加成员；2–6 成员限制；谁在说话/谁在等；滚动/回到底部；群聊通知点击落点 |
| B4 | 会话新建（新对话/从 agent/从项目） | 有 | `[AS]`：“start chatting”；`[M]` 共享 sessions；`[SESS]` 会话模型；公开 Issue #173266（canonical `session.create` 拒绝 `source=mobile`，4001） | 可达 agent；项目/工作区选择；gateway 会话 API | 从首页/agent/项目/分享入口新建；新会话是否可见（#173069 落在隐藏 Bot Chat）；新建后发送是否 4001 |
| B5 | 会话列表、切换、分组、筛选、固定/归档 | 部分 | `[AS]` 与 Desktop 同步；公开 Issue #175205（分组/筛选不持久）、#172851（Pinned+Working 组合筛选）、#171678（倒序）、#171199（按 agent 或 project，空项目不显示）、#172287/#172212（cron/内部会话混入） | 本地缓存 + 服务端 session 元数据；pin/archive 字段 | 按 Agent/Project 分组；Pinned/Working/Show/Include hidden；杀进程后筛选是否保留；空项目；cron 是否淹没列表；归档 |
| B6 | 会话搜索（标题/内容/ID） | 无/待验证 | 服务端有 SQLite FTS5 与 `session_search` 工具（`[SESS]`/`[TOOLS]`）；Desktop 有会话搜索与按 ID 搜索（`[DESKTOP]`）；**未找到移动端搜索 UI 的官方说明** | 服务端检索索引；移动端是否暴露搜索入口未知 | 首页/会话列表有无搜索框；能否按标题/内容/ID；范围（当前 agent/全部实例）；结果跳转与高亮 |
| B7 | 跨端同步/续聊（Desktop/Web/CLI） | 有 | `[M]`：共享 sessions/memory/skills/routines；`[AS]`：“Chats stay in sync with Hermes Desktop”；`[SESS]`：gateway 拥有会话，多端同开同一历史；`[MOBILE]` 官方页面 | 同一 gateway/profile；网关 session 权威；客户端同步协议 | Desktop 发消息手机实时看到；手机发消息 Desktop 看到；离线期间消息补齐；#174207（web 消息在手机缺失）、#173926（Desktop 不实时渲染手机消息）、#165023 |
| B8 | 会话管理（重命名/标题/自动标题/删除/导出） | 部分 | `[SESS]` 有标题、自动生成、`/title`、删除/列表；移动端公开 Issue 未见完整证据 | session 元数据；服务端权限（personal owner） | 手机能否重命名/删除/导出；自动标题语言；删除确认；删除后其他端表现 |
| B9 | 单会话多端接管/并发 | 部分 | `[SESS]`：同一会话可在 CLI/TUI/Desktop 同时打开，任一端发送加入同一历史；`[M]` 移动端共享 session | gateway 串行化 turn；每端连接 | 两端同时发消息；一端在跑 turn 另一端发送（排队/引导/打断）；重复渲染 |
| B10 | 跨 agent `@session` 引用/链接 | 部分 | `[SESS]`/`[DESKTOP]` 有 cross-agent `@session` 链接；公开 Issue #175255：iOS 回复里的 `@session:` 与 workstream 链接不可点，隐藏 session 不可达 | 会话引用解析；权限；隐藏会话可达性 | 回复中出现 `@session` 是否可点；隐藏会话能否打开；Android 对比 |
| B11 | 共享内存/技能/例行任务 | 有 | `[M]`：同一 gateway 共享 sessions/memory/skills/routines；`[AS]` 每 agent 自带 memory/skills | 同一 profile/agent | 手机改技能/记忆后 Desktop 是否同步；跨 agent 隔离 |
| B12 | 智能体设置页（模型/服务商/技能/连接/项目/例行/产物） | 有 | 公开 Issue #171838 描述 iOS agent 设置页包含 model、Providers、Skills、Connections、Projects、Routines、Artifacts，顶部有 agent carousel；`[AS]` 各屏 | 可达 agent；服务端 capability | 这些分区是否齐全；空状态；入口层级（#175110：Kanban 在 Work 下，太深） |
| B13 | 看板（Kanban）/多智能体任务监督 | 部分 | `[KANBAN]` 服务端；`[MOBILE]` 未提单列；公开 Issue #175110（移动端把 Kanban 收在 agent dashboard 的 Work 下）、#99397/#87186（触屏看板） | 服务端 kanban dispatcher/工具集；移动端页面 | 手机能否看板/拖拽/改状态/回答决策；与 Desktop 同步；返回路径 |
| B14 | 记忆管理（查看/编辑/搜索/写入审批） | 部分 | `[AS]`：“it remembers what you tell it”；`[MEM]` 记忆机制；公开 Issue #171322 将“memory editing”列为移动端缺口；#172307 记忆服务商设置页崩溃（Android） | 记忆文件/服务；写入审批；Memory provider | 手机能否查看/编辑 MEMORY/USER；是否可搜索；写入审批弹窗；与 Desktop 一致 |
| B15 | 智能体会话（Bot Chat）模型 | 部分 | `[AGENTS]`：每个 agent 有 canonical Bot Chat；公开 Issue #173069：手机消息落入隐藏的“Bot Chat”，两端都看不见；#147573/#168775 cron 投递到 Bot Chat 的渲染问题 | Agents 插件；canonical session | 新消息落到哪个 session；Bot Chat 是否可从手机进入；隐藏后如何找回 |

## C. 对话渲染、流式、工具过程

| # | 能力项 | 结论 | 官方公开证据 | 依赖/前置条件 | 真机必验 |
|---|---|---|---|---|---|
| C1 | 基础 Markdown（粗体/斜体/列表/链接） | 有（部分） | 公开 Issue #173277（要求对齐 WebUI/Desktop 与 Mobile 的 Markdown 渲染）、#174644（隐藏 tool/thinking 后黑屏）表明移动端有渲染层；官方 Desktop 文档描述流式 Markdown；移动端专门说明缺失 | 原生渲染器；长文本/嵌套 | 列表/引用/链接/粗斜体/删除线/任务列表；复制纯文本；超长段落滚动 |
| C2 | 表格 | 无/待验证 | 未找到移动端表格渲染的官方说明；#173277 是“对齐 Markdown”笼统请求；`[DESKTOP]` 有表格渲染 | 渲染器支持；横向滚动/换行策略 | 宽表格是否横向滚动/换行/截断；表头固定；复制 Excel 兼容？ |
| C3 | 代码块（语法高亮/复制/换行） | 无/待验证 | 未找到移动端专用说明；#173277；`[DESKTOP]` 有代码块 | 渲染器/等宽字体/主题 | 长代码块是否横向滚动；复制是否含围栏；语言标签；深色模式；字体大小 |
| C4 | 流式输出（逐 token/实时） | 部分 | 服务端流式与活动时钟见 `[CONFIG]`（stream tokens/tool heartbeats）；公开 Issue 显示 Working/Thinking 状态（#154556、#160581）；未找到“移动端逐 token”官方文案 | WebSocket/SSE；服务端 turn 事件；客户端渲染节流 | 是否逐字/分块显示；断线重连后是否补全；是否会重复/截断；滚动是否跟随 |
| C5 | 工具调用真实过程（名称/参数/结果/耗时/状态） | 部分 | `[DESKTOP]` 流式展示工具输出；公开 Issue #174644（Android 可关闭 tool calls/thinking；长工具会话黑屏）、#158390（Live Activity 显示“Thinking · 0 tools”）、#172821（语音消息露出 server 路径/MEDIA/@file 脚手架） | 服务端事件含 tool_start/tool_end；客户端可折叠；敏感参数脱敏 | 是否能看到工具名/参数/结果/耗时；长输出折叠；是否暴露路径/token；关闭 tool/thinking 后是否仍能看消息；复制 |
| C6 | Thinking / reasoning 展示与开关 | 部分 | 公开 Issue #174644 明确 Android 可把 tool calls 和 thinking 关掉；#173650（iOS Thinking slider 缺 Persistent 档）；#153276（长会话 reasoning_details 使打开慢） | 模型推理内容；产品是否默认展示；隐私/体验开关 | 默认展示策略；开关位置与持久化；隐藏后是否影响阅读；长会话性能 |
| C7 | 消息状态（发送中/已发送/已送达/失败/未送达/排队） | 部分 | 公开 Issue #175048（“Not delivered · Retry”一直钉住）、#174886（/reload mcp 重复 Not delivered）、#173623（mid-turn 发送语义）、#160581（假 running） | 客户端消息状态机 + 服务端 ack；幂等键 | 各状态视觉是否区分；重试是否重复；杀进程/重连后状态；队列/引导提示 |
| C8 | 消息操作（复制/表情/分支/重试/引用/编辑/重新生成/朗读） | 部分 | 公开 Issue #175398 明确 iOS 回复操作行有 copy、react、branch、retry，**没有 Listen**；#171322 请求 quote/reply、edit/regenerate；#175398 提到 Android parity 请求 | 消息级操作 API；服务端分支/重试语义 | 长按/操作行有哪些；branch 后会话树；重试是否重复；引用/编辑是否可用；朗读（#175398） |
| C9 | 图片/媒体内联渲染 | 部分 | 公开 Issue #156814（Markdown 图片与 MEDIA 附件渲染在末尾而非原位）、#172311（旧图片变 `[Image attached at: …]` 文本）、#155025（照片上传但未进 prompt）；`[VISION]` 服务端视觉 | 上传接口；媒体缓存；Markdown 渲染 | 新发图片原位显示？历史图片是否缩略图？点击预览/保存；视频/音频卡片 |
| C10 | LaTeX/数学、Mermaid、HTML artifacts、生成式 UI/插件块 | 部分 | `[DESKTOP]` 有富文本/插件块；公开 Issue #158818（`::preview{file=…}` HTML 只显示文件 chip）、#147642（iOS 请求内联 HTML/图表）、#171267/#172004/#171433/#171349（插件块、生成式 UI、`::nextsteps`/`::followups` 指令） | 客户端渲染能力；服务端 block 协议；版本偏斜（#173966） | 数学公式/Mermaid/HTML/图表/插件卡片/按钮；未知 block 是否降级为可读文本而非乱码 |
| C11 | 长会话打开/分页/历史完整性 | 部分 | 公开 Issue #153276（iOS 打开长会话慢：`/messages` 1.63 MB，42% 是 reasoning_details）、#174644（Android 黑屏）、#174645（超长会话 steer 失效）、#171199（空项目不显示） | 分页/按需加载；服务端 history API；压缩 | 500/1000+ 消息会话打开耗时；回滚历史；隐藏 tool/thinking 后是否还有内容；内存/闪退 |
| C12 | 附件/产物（Artifacts）预览 | 部分 | 公开 Issue #170814（iOS 点 .md 只开源码）、#157313（产物面板重复/幽灵项）、#168775（cron 投递存原始 MEDIA 路径） | 文件下载/缓存；Quick Look/WebView；内容类型 | PDF/图片/Markdown/CSV/HTML 预览；下载/分享；重复项；大文件 |

## D. 任务控制、审批、后台、定时

| # | 能力项 | 结论 | 官方公开证据 | 依赖/前置条件 | 真机必验 |
|---|---|---|---|---|---|
| D1 | 停止/取消当前 turn | 有 | 公开 Issue #173595 提到“Desktop/Mobile/web Stop button”；`[DESKTOP]` Stop；`[M]` 无专门说明 | 服务端可中断 turn；客户端发 cancel | Stop 后服务端是否真停；已排队消息是否保留；停止后是否还能继续；后台进程是否也停（#173595 请求可选） |
| D2 | 审批（approval，允许/拒绝/始终允许） | 有（卡片）/冲突（推送） | `[M]` 推送类别“Approvals & Questions”；`[DESKTOP]` 审批卡；公开 Issue #174503（smart approval 无推送、超时阻断）、#172427（请求通知内直接回答）、#157800（gateway-hosted session 审批推送无法在 mobile 回答）、#174503 默认审批超时 300s | `approvals.mode` / 工具策略；推送通道；审批状态持久化 | 审批卡字段（命令/工具/风险）；Allow once/Always/Deny；手机锁屏时推送；不点推送直接进 App 是否还能看到；超时；历史记录 |
| D3 | sudo 密码 / 敏感输入遮罩卡 | 部分 | 公开 Issue #175428：push relay 会发“Password needed”，但移动端没有遮罩输入卡，turn 以 `sudo: a password is required` 结束；Web Dashboard 有遮罩卡 | 服务端 sudo 提示协议；安全键盘；不把密码写入 LLM/日志 | 手机端能否输入 sudo 密码；是否进上下文/日志；取消/超时；与其他 secret 输入（API key）一致 |
| D4 | 追问（clarify/提问卡片） | 部分 | `[TOOLS]` 有 clarify 工具；公开 Issue #171318（已答 clarify 在历史中丢失）、#144159（重连时 clarify 变 undelivered）、#149743（clarify 之前的助手文本不显示，Android） | 服务端 clarify 事件；客户端选项/自由文本；重连恢复 | 选项/多选/自由文本；回答后是否进历史；重连/锁屏后是否还能答；超时；多问题 |
| D5 | 插话/引导/排队（steer / queue / interrupt） | 部分 | `[CONFIG]` `display.busy_input_mode`（steer/queue/interrupt 等）；公开 Issue #173623（iOS 应遵守 busy_input_mode，现走 Stop）、#174645（Android 超长会话只能队列）、#172745（Android 缺 pre-tool 更新以支持 steer）；`[SESS]` 忙时消息处置统计 | 客户端在 turn 运行中发送的语义；服务端支持 steer；UI 明示 | 运行中发送是排队还是引导；是否有“Queued/Steered”提示；如何取消排队；长会话是否失效 |
| D6 | 后台任务/长任务继续（切后台/锁屏不杀） | 有（服务端） | `[CONFIG]`：`ws_orphan_activity_stale_s` 默认 600s，客户端缺席但仍在产出的 turn 继续跑，不因关笔记本/手机后台而取消；`[M]`：手机连 gateway，gateway 持续运行；`[AS]` “gets to work while you're away” | 服务端 gateway 进程存活；手机可重连；后台执行策略 | 发起 60–120 秒任务后锁屏/切后台；服务端是否继续；回来是否看到进度/结果；通知是否到；是否误判离线 |
| D7 | 后台任务完成通知/收件箱 | 有（推送）/部分（历史） | `[M]` 推送类别“Automations & Deliveries”、Sub-agent Completions；`[AS]` 任务完成通知；公开 Issue #172381（请求可滚动 Automations 历史）、#171525（Android 无 Inbox、cron session 隐藏）、#174632（cron 推送不可靠） | connector 插件；推送配对；cron 投递配置；Inbox/session 落地 | 完成推送是否到；点开是否到正确 session；历史在哪看；重复通知；cron 结果是否落 Inbox |
| D8 | 子智能体/委派与完成状态 | 有（推送开关）/部分（UI） | `[M]` “Sub-agent Completions”单独开关；`[TOOLS]` `delegate_task`；公开 Issue #173255（后台子 agent 完成后仍 Working，Android）、#171878（下一 turn 时助手回复消失） | 服务端子 agent 生命周期；推送；状态事件 | 子 agent 列表/状态；完成推送；后台/锁屏；失败/超时是否可见 |
| D9 | 定时任务/Routines 创建与管理 | 有 | `[AS]`：“Set up routines that run on a schedule, like a briefing every morning”；`[MOBILE]` #2 Routines“Tell Hermes what you need and when”；`[CRON]` 创建/列表/暂停/恢复/立即运行/删除 | 服务端 cron；时区；投递目标；技能绑定 | 手机创建/暂停/立即运行/删除；自然语言创建；自然语言时区；编辑后是否同步；投递目标选择 |
| D10 | 自动化投递/Webhook/外部触发 | 部分 | `[CRON]` 投递；`[M]` “Automations & Deliveries”类别；公开 Issue #174157（webhook run 回复按 Agent Replies 推送，忽略 Automations & Deliveries 开关）、#167847（source=tool/cron deliver=local 仍推送） | 服务端 cron/webhook；推送适配器分类正确 | 投递开关是否生效；分类是否正确；重复/漏推；webhook 结果落哪个 session |
| D11 | 后台进程与 turn 生命周期关系 | 部分 | `[CONFIG]` `ws_orphan_activity_stale_s`；公开 Issue #173595 请求 Stop 时可选择结束后台进程；`[SESS]` 后台完成通知 | 服务端 process_manage/背景任务；Stop 语义 | Stop 是否只停 turn；后台进程是否继续；如何单独杀后台；杀后通知 |
| D12 | 定时/后台任务的“假工作”状态 | 部分 | 公开 Issue #160581（完成会话仍 running/计时不停）、#173184（Android 会话列表 stale working timer）、#174478（Bots roster 空闲仍 Working）、#171281（Android 已完成仍 Thinking） | 客户端重连对账；服务端权威状态；时间戳 | 任务结束后状态是否立刻恢复；重连后是否纠正；计时是否基于 last activity 而非创建时间 |

## E. 配置、管理、账户

| # | 能力项 | 结论 | 官方公开证据 | 依赖/前置条件 | 真机必验 |
|---|---|---|---|---|---|
| E1 | 每会话模型选择 | 有 | `[AS]`：“Each chat can use a different model”；`[CONFIG]` 模型配置；公开 Issue #171919（模型选择器空）、#147319（Android 变体同名/文本裁剪）、#158657（手机改模型 Desktop 不生效） | 服务端模型目录；provider 凭证；会话级覆盖 | 每会话切换；是否影响其他端/旧消息；选择器加载；失败回退提示；reasoning effort（#175488、#173650） |
| E2 | 服务商连接/自带账号 | 有 | `[AS]`：“connect a model provider account you already have”；`[MOBILE]` Providers 截图（Nous Portal、ChatGPT、Anthropic、xAI、OpenRouter）；`[AUTH]`/`[CONFIG]` | OAuth/API key；provider 配置；凭证存储 | 连接/断开 provider；API key 遮罩；OAuth 浏览器流；多账号（#174985 连接器账号 Inactive） |
| E3 | Skills 管理屏 | 有 | `[AS]`：“Skills ... each have their own screen”；`[SKILLS]`；公开 Issue #173159（请求技能 secret 捕获/API key 输入的遮罩卡） | 服务端 skills；安装/启用；技能来源 | 列表/安装/启用/禁用/查看；技能密钥；与 Desktop/CLI 同步；搜索 |
| E4 | MCP 管理屏 | 有 | `[AS]`：“MCP servers ... each have their own screen”；`[MCP]`；公开 Issue #175042（原地升级后 `/reload mcp` 无法刷新 stdio MCP）、#174886（`/reload mcp` 显示 Not delivered） | 服务端 MCP 配置；stdio/HTTP；OAuth；工具过滤 | 添加/测试/启用/禁用/删除；工具列表；OAuth；reload 语义；错误展示 |
| E5 | 插件管理/更新 | 有 | `[AS]`：“plugins ... each have their own screen”；`[PLUGINS]`；公开 Issue #173588（插件更新成功横幅堆叠无关闭）、#173161（Android 推送配对失败）、#175042 | 服务端插件系统；插件目录；权限 | 安装/启用/禁用/更新/卸载；更新横幅；插件块渲染；权限/信任提示 |
| E6 | API keys / Providers / Config file 屏 | 有 | `[AS]`：“API keys and the config file each have their own screen, so you can manage Hermes from your phone”；`[CONFIG]` | 服务端配置；密钥存储；权限；只读/可写 | API key 是否遮罩/可复制；config 编辑是否危险操作需确认；保存后生效/重启提示；并发修改冲突 |
| E7 | 记忆/记忆服务商设置 | 部分 | `[AS]` 记忆；`[MEM]`；公开 Issue #172307（Android Memory Provider 设置页解码错误）、#171322（缺 memory editing） | 服务端 memory provider；密钥 | 记忆查看/编辑/删除；provider 配置；写入审批；同步 |
| E8 | 连接器（Connections：Notion/Slack/Asana/Canva 等） | 有 | `[AS]`：“use apps like Notion, Slack, Asana and Canva once you connect them”；`[MOBILE]` #3 Connections；`[TOOLS]` `manage_connections`；公开 Issue #171596（manage_connections 挂起、无审批/登录卡）、#174985（两账号时显示 Inactive） | Nous Portal 托管连接器；OAuth；插件工具集 | 连接/断开/重新授权；账号多开；审批/登录卡是否出现；工具是否出现在 agent |
| E9 | 设备访问（Calendar/Reminders/Health/Contacts/location/alarms/timers） | 冲突/待验证 | `[TOOLS]`/`[TREF]`：connector 0.23.6+ 默认安装，16 个 `mobile_device` 工具，按 agent 授权，Reminders 仅 iOS；`[REL-1.0.0]` 说默认 connector 含 calendar/reminders/health/location；`[M]` FAQ 却说 Device Access integrations “not currently enabled”；公开 Issue 显示 Device Access 设置/配对（#147777、#173159 附近） | connector 插件启用；手机权限（日历/提醒/健康/通讯录/位置/闹钟）；逐 agent grant | 是否有 Device Access 入口；能否授权；16 工具是否可用；撤销/缩小范围是否立即取消请求；健康/通讯录数据是否进入上下文；iOS 提醒事项；Android 不可用 |
| E10 | 通知设置（配对/类别/来源/测试） | 有 | `[M]` 步骤 6；`[AS]`；`[REL-1.1.0]` 桌面通知托盘含 Hermes Mobile QR（非移动端 UI 证据）；公开 Issue #174580（iOS 卡在 Checking...）、#173161（Android 配对失败）、#173725（新 profile 缺 push 凭证） | connector 插件；APNs 权限；推送配对；服务器可达 | 每实例配对/解绑；THIS DEVICE/PLUGIN/SERVER PLATFORM 状态；Notify Me About 四类；Desktop Messages 三档；Sub-agent；Send Test；每 profile 推送 |
| E11 | 账户/订阅/商店/恢复购买 | 有 | `[M]` FAQ：取消/恢复/切换账户/商店隐藏/删除账户；`[AS]` IAP；`[MOBILE]` Nous Portal 卡片 | Apple ID 与 Nous 账户一致；IAP；Cloud 订阅 | 购买/恢复（真实支付另测）；两 Nous 账户；Hide My Email；商店隐藏；取消后 Cloud 扣额度 |
| E12 | 删除账户/隐私模式 | 有 | `[M]` FAQ：Settings → Nous Portal → `...` → Delete Account（7 天后生效）；Privacy Mode 在 Portal 设置；`[AS]` 隐私政策 | 确认弹窗；7 天窗口；订阅取消 | 删除入口/确认/取消；7 天倒计时；隐私模式与推理存储；导出请求 |
| E13 | Face ID / 应用锁 | 有 | `[AS]`：“Lock the app with Face ID to keep your agents and conversations private”；`[M]` 未展开 | Face ID/生物识别权限；后台快照 | 开启/关闭；冷启动/后台返回何时要求；失败回退；通知预览是否仍显示；App Switcher 截图遮挡 |
| E14 | 外观/字体/语言设置 | 部分 | 公开 Issue #148341：Settings 有 Look & Feel（appearance/canvas/font）、Chat、Behavior、About，**无 Language**；#170850 请求自定义字体；#148341 说明其他 Hermes surface 有 17 语言 | 本地设置存储；主题 | 外观/字体/画布；是否有语言项；跟随系统语言；深色模式；动态字体/字号 |
| E15 | 多机器/每机器创建 agent（Create on） | 部分 | `[CROSS]`（Desktop 的 Create on 选择器）；`[AS]` 多机同列；移动端未见明确说明 | 多连接；服务端 profile 创建 | 手机新建 agent 时能否选机器；创建后归属；跨机同名 |

## F. 语音、附件、媒体

| # | 能力项 | 结论 | 官方公开证据 | 依赖/前置条件 | 真机必验 |
|---|---|---|---|---|---|
| F1 | 实时语音对话（Live voice，免手持） | 有 | `[AS]`：“Live voice lets you talk to your agent hands-free”；`[MOBILE]` 未单列；`[VOICE]` 服务端；公开 Issue #175595（GPT-Live 不委派给 Hermes）、#171855（静音丢话）、#171856（背景音打断）、#175031（Android 锁屏/后台请求） | 麦克风权限；实时语音 provider；音频会话；网络 | 连接/开始/结束；打断与轮次；静音；锁屏/切换 App 是否继续；外放/耳机/蓝牙；中文识别；错误与重试 |
| F2 | 语音消息（录制/发送/转写/播放） | 有 | `[AS]`：“you can send voice messages too”；`[TTS]` 语音消息转写；公开 Issue #171603（不自动转写，除非 ChatGPT 登录；stt.provider 未被使用）、#171166（Android 语音消息变成普通文件，不走 STT）、#172821（语音气泡露出脚手架）、#174463（插件 TTS Ogg/Opus 在 iOS 无声） | 麦克风；STT provider；音频编码；上传 | 录制/取消/发送；发送后是否自动转写；转写失败提示；播放/进度/倍速；后台录音；锁屏；中文/标点；语音气泡是否泄漏路径 |
| F3 | 语音输入/听写（键盘旁麦克风） | 有 | `[AS]` 语音消息；公开 Issue #171386（Android 设备端引擎约 6 行后停、仍走 Hermes 转写?）、#171657（中文听写恢复标点/纠错请求）、#171636（听写语言独立于界面语言）、#167877（后台继续录音） | 系统语音识别/服务端 STT；麦克风权限；语言设置 | 中文听写；标点；长句；识别引擎（设备端/服务端）；语言是否跟随系统；错误/权限拒绝 |
| F4 | TTS/朗读（Read aloud / Listen） | 部分 | `[TTS]` 服务端文字转语音；`[DESKTOP]` 每条回复“Read aloud”和“Read replies aloud”；公开 Issue #175398：iOS 回复操作行无 Listen，TTS 只能走 Live voice/语音消息播放；#174463 插件 TTS 无声 | TTS provider；音频播放；系统音频会话 | iOS 是否有单条朗读/自动朗读；长文本；切换 voice/provider；插件 TTS 格式；无声/中断 |
| F5 | 图片/照片/相机（多选、HEIC、粘贴） | 有（部分） | `[AS]`：分享照片/视频/文件；`[REL-1.1.0]`：iPhone HEIC 照片可粘贴；公开 Issue #173565（iOS 请求从输入框拖放/粘贴图片）、#168643（iOS 一次多拍/多选）、#155025（照片上传但未进 prompt） | 照片/相机权限；上传接口；HEIC 转换；多选 | 从相册选/直接拍/多选/HEIC/粘贴；上传进度/取消；是否真正进入 prompt（#155025）；缩略图；大图压缩 |
| F6 | 文件/视频/音频/PDF/zip 上传下载 | 有（部分） | `[AS]`：分享链接、照片、视频、文件；`[VISION]` 视觉；公开 Issue #174811（42 MB 视频失败，2.9 MB 可播）、#172108（3 MB zip + Ultra thinking 5h41m 未完成）、#168775（cron MEDIA 路径） | 服务端上传大小/超时；媒体下载/转码；原生播放器 | 分别传 PDF/zip/音频/3 MB 视频/10 MB+ 视频；大小/时长上限；进度/取消；下载/播放/分享；失败提示 |
| F7 | 从其他 App 分享（Share Sheet/分享扩展） | 冲突/待验证 | `[AS]`：“Share links, photos, videos and files to any agent from another app”；公开 Issue #172193 请求 iOS Share Extension 在分享表单列出 Hermes；#171322：Android 分享只能选 Bot Chat，不能选会话/新建会话；#172193 尚未关闭 | iOS Share Extension 目标；App Group/共享容器；目标会话选择 | 从 Safari/照片/Files 分享时是否出现 Hermes；分享后落到哪个会话；能否选已有会话/新建；冷启动/登录态；链接/图片/视频/文件分别测 |
| F8 | 剪贴板/拖放 | 部分 | `[AUTH]` 提到浏览器安全上下文剪贴板限制（Web 端）；公开 Issue #173565 请求 iOS 输入框粘贴图片；#167137 HEIC 粘贴 | 系统剪贴板权限；图片粘贴 | 粘贴文本/图片/文件；从其他 App 复制后粘贴；是否提示 |
| F9 | 语音设置（Live vs 非 Live、引擎、语言） | 部分 | 公开 Issue #171438（请求把 Live/非 Live 做成一个清晰选择）、#171636（听写语言独立）、#171603（STT provider 未用）、#171386（设备端引擎） | 设置页；服务端 STT/TTS/voice provider | 设置项是否完整；切换后是否生效；引擎/语言；默认行为；保存/同步 |

## G. 通知、实时活动、系统集成、平台、本地化

| # | 能力项 | 结论 | 官方公开证据 | 依赖/前置条件 | 真机必验 |
|---|---|---|---|---|---|
| G1 | 推送通知（APNs） | 有 | `[M]` 步骤 6；`[AS]`；`[REL-1.0.6]` 修复 Cloud push；`[REL-1.1.0]` 推送保持；公开 Issue #174632（cron 推送不可靠）、#173725（新 profile 缺 push 凭证）、#174157（webhook 归类错误） | APNs 权限；connector 插件；push relay；配对；服务器可达 | 前台/后台/锁屏/杀进程各收一次；重复/漏推；延迟；每 profile；每实例；网络切换 |
| G2 | 通知类别与开关 | 有 | `[M]`：Agent Replies / Approvals & Questions / Automations & Deliveries / Gateway Status；Desktop Messages：Always / Only when I'm away / Never；Sub-agent Completions；Send Test；公开 Issue #175343（system 被 relay 过滤）、#174157、#174632 | 服务端正确分类；relay 不过滤；客户端开关 | 每一类单独触发；开关关闭是否不推；Desktop Messages=Only when I'm away 在电脑活跃时是否跳过；system/Gateway Status；Send Test |
| G3 | 通知内容端到端加密与锁屏隐藏 | 有 | `[M]`：预览在 agent 端 AES-256-GCM 加密，手机端解密；relay/OS 看不到；不可用时发无内容 alert；iOS 锁屏或密钥不可用时退化为无内容、无操作（`[M]` FAQ）；`[TOOLS]` Live Activity 快照只带计数/时间/keyed id | 加密密钥；钥匙串；锁屏状态；推送体积 | 锁屏预览是否有正文；密钥不可用（重启/未解锁）是否无内容；通知是否带操作；加密失败是否明文（绝不能）；截图/录屏是否泄漏 |
| G4 | 通知内操作（回复/审批/回答提问） | 冲突/待验证 | `[AS]`：“you can reply or approve from the notification”；但 `[M]` FAQ 说 iOS 锁屏/密钥不可用时通知“no message content or actions”；公开 Issue #172427（请求无需打开 App 回答审批/提问，含 Apple Watch）、#174503（审批推送不到）、#157800 | iOS notification actions；解密后 payload；服务端可接受回复；App 生命周期 | 锁屏/解锁时通知是否出现 Reply/Approve；点击后是否进正确会话；回复是否送达；权限；Apple Watch（若有） |
| G5 | 通知点击深链（正确会话/正确消息） | 部分 | 公开 Issue #174456（先显示上一个会话，二次点才目标）、#174729（打开正确会话但新回复缺失，需 catch-up/refresh）、#174207（web 消息手机缺失）、#171755（群聊通知打开隐藏 backing session） | 目标 session/message id；冷启动路由；catch-up | 冷启动/后台/前台三种状态点击；同会话多消息；群聊；是否滚到新消息；是否重复 |
| G6 | Live Activity（锁屏 + 灵动岛） | 有 | `[AS]`：“A Live Activity on your Lock Screen and in the Dynamic Island shows which agents are working”；`[TOOLS]` 隐私：快照只带 counts、times、keyed ids，不带 names/text；公开 Issue #175262（显示通用黄色人像而非 agent 头像）、#158390（停在“Thinking · 0 tools”） | ActivityKit（iOS 16.1+；App 最低 26.0）；Live Activity 权限/plist；服务端 activity 快照；推送更新 | 锁屏/灵动岛是否出现；显示哪些 agent/计数/时间；是否泄漏名字/文本；启动/更新/结束；多 agent 并发；超时/卡住；点击跳转；图标/头像（#175262） |
| G7 | Siri / 快捷指令 / 控制中心 / 操作按钮 | 有 | `[AS]`：“Siri, Shortcuts, Control Center and the Action button can start a chat or live voice” | App Intents/Shortcuts；Siri 权限；快捷指令；操作按钮映射 | 首次授权；从 Siri/快捷指令/控制中心/操作按钮启动；是否新建/继续正确会话；锁屏可用；Live voice 启动；失败提示 |
| G8 | iPad / iPhone↔iPad / Mac / visionOS | 部分 | `[IT]`：iPhone/iPad universal；App Store 文案“Designed for iPad. Not verified for macOS.”；兼容性列出 Mac（Apple M1+）与 visionOS 26；公开 Issue #174387（iPad mini 按钮无响应）、#174646（iPad Pro 第4代 OS 27.4 崩溃）、#161128（iPhone↔iPad 连续性不刷新） | iPadOS 26；界面自适应；多窗口/键盘；Handoff/continuity（若支持） | iPad 布局/按钮/键盘；横竖屏；iPhone↔iPad 同步；Mac 上运行（非原生）；visionOS 未验证 |
| G9 | 简体中文 / 多语言 | 无/冲突 | `[IT]`：`languageCodesISO2A=['EN']`；App Store 页面 Languages=English；`[LANG]` 只覆盖 CLI/TUI/Desktop；公开 Issue #148341（open，移动端无 i18n，Settings 无 Language）、#171322（无 zh-Hans/zh-Hant） | App 自身 String Catalog；服务端/推送语言；App Store 元数据 | 系统语言切简体中文后 App 是否中文；是否有语言选项；日期/数字/单位；通知/推送/实时活动语言；App Store 中国区不可售（需非 CN ID） |
| G10 | 安全/鉴权边界 | 有 | `[AUTH]`：remote 必开 sign-in gate；无 `--insecure`；fail-closed；native bearer 隔离（`hmb_` mobile token）；`[M]` 官方 App 警告；`[SEC]` | HTTPS；OAuth/OIDC；token 存储；证书校验 | 自签证书/用户 CA（#171495 Android 不信任）；MITM 防护；token 不落明文日志；退出登录撤销；多账号 |
| G11 | 官方应用识别/下载来源 | 有 | `[M]` FAQ：只从 Nous Research 发布的 App Store/Google Play 安装；非官方 App 输入凭据后撤销；`[AS]` bundle/开发者；`[IT]` seller | 官方商店页；bundle id；开发者 | 商店开发者名、bundle、版本；TestFlight vs 商店版差异（#171553）；仿冒 App 识别 |
| G12 | 服务端驱动/热更新（非商店） | 无/部分 | 公开 Issue #173966（请求服务端更新部分移动端内容，减少商店审核等待；提到 25 个修复排队、旧版 409）；官方未承诺 | 服务端能力协商；客户端渲染降级；版本门槛 | 未知 block/新功能在旧 App 上是否安全降级；409 提示；是否强制升级 |
| G13 | 其他 Apple 系统集成（主屏/锁屏小组件、StandBy、Apple Watch、Handoff、专注模式、文件 App） | 无/待验证 | App Store 只明确 Siri、快捷指令、控制中心、操作按钮、Face ID、Live Activity、通知；**未提**主屏小组件/StandBy/Apple Watch/Handoff/专注模式/文件 App 集成；公开 Issue #172427 提到 Apple Watch（作为请求），#161128 提到 iPhone↔iPad 连续性不刷新 | 对应系统扩展/App Intents/Focus filter/Handoff；Apple Watch 需 watchOS App | 是否有主屏/锁屏小组件、StandBy、Apple Watch 动作通知、Handoff、专注模式过滤、文件 App 集成；逐个确认“无”也算结论 |

## 统计（按当前公开证据，截至 2026-12-25）

- 共 **96** 项能力/流程：以“有”为主证据 **49** 项（纯“有”38、有（服务端）4、有（部分）3、混合状态 4：有（Cloud 场景）1、有（卡片）/冲突（推送）1、有（推送）/部分（历史）1、有（推送开关）/部分（UI）1）；纯“部分” **38** 项；“无/待验证/冲突” **9** 项（无/待验证 4、冲突/待验证 3、无/冲突 1、无/部分 1）。
- “有”的项里，多数来自 App Store 文案、Mobile 文档、官方 `/mobile` 页或服务端文档；**没有一项经过真机验证**。
- 公开 Issue 标题含 Mobile 共 387 条（187 bug、107 feature、93 其他）；其中高相关缺陷集中在：通知/实时活动、会话列表状态、同步、审批、语音/STT、附件、iPad/Android 兼容、i18n。

## 来源 URL 索引

- `[M]` https://hermesagent.com/docs/user-guide/mobile
- `[AUTH]` https://hermesagent.com/docs/user-guide/features/webapp-auth
- `[AS]` https://apps.apple.com/us/app/hermes-agent-by-nous-research/id6807440627
- `[IT]` https://itunes.apple.com/lookup?id=6807440627&country=us ；CN 验证 https://itunes.apple.com/lookup?id=6807440627&country=cn
- `[MOBILE]` https://hermesagent.com/mobile
- `[SESS]` https://hermesagent.com/docs/user-guide/sessions
- `[AGENTS]` https://hermesagent.com/docs/user-guide/bot-mode
- `[PROFILES]` https://hermesagent.com/docs/user-guide/profiles
- `[SKILLS]` https://hermesagent.com/docs/user-guide/features/skills
- `[MCP]` https://hermesagent.com/docs/user-guide/features/mcp
- `[PLUGINS]` https://hermesagent.com/docs/user-guide/features/plugins
- `[CRON]` https://hermesagent.com/docs/user-guide/features/cron
- `[VOICE]` https://hermesagent.com/docs/user-guide/features/voice-mode
- `[TTS]` https://hermesagent.com/docs/user-guide/features/tts
- `[VISION]` https://hermesagent.com/docs/user-guide/features/vision
- `[TOOLS]` https://hermesagent.com/docs/user-guide/features/tools#phone-access-through-hermes-mobile
- `[TREF]` https://hermesagent.com/docs/reference/tools-reference#mobile_device-toolset-hermes-mobile-plugin
- `[LANG]` https://hermesagent.com/docs/user-guide/features/language-packs
- `[SSH]` https://hermesagent.com/docs/developer-guide/gateway-ssh-clients
- `[CROSS]` https://hermesagent.com/docs/user-guide/multi-connection-desktop
- `[KANBAN]` https://hermesagent.com/docs/user-guide/features/kanban
- `[MEM]` https://hermesagent.com/docs/user-guide/features/memory
- `[CONFIG]` https://hermesagent.com/docs/user-guide/configuration
- `[SEC]` https://hermesagent.com/docs/user-guide/security
- `[DESKTOP]` https://hermesagent.com/docs/user-guide/desktop
- `[REL-1.0.0]` https://github.com/NousResearch/hermes-agent/releases/tag/v1.0.0
- `[REL-1.0.6]` https://github.com/NousResearch/hermes-agent/releases/tag/v1.0.6
- `[REL-1.1.0]` https://github.com/NousResearch/hermes-agent/releases/tag/v1.1.0
- `[GH-<编号>]` https://github.com/NousResearch/hermes-agent/issues/<编号>（如 #172427、#174503、#148341、#171322、#173564、#175740、#173966）
- 387 条 Issue 索引：`raw/gh_issues_mobile_all.json`；关键 Issue 详情：`raw/gh_issue_details.json`
