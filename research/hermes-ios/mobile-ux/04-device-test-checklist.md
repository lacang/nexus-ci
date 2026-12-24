# 真机集中测试清单草案（一次性，官方 iOS App）

- 目的：只补**公开资料无法确认/互相冲突**的点；不重复官方文档已明确、且不影响结论的功能。
- 对象：官方 App `Hermes Agent by Nous Research`，App Store 美国区版本 `1.0`（2026-12-16），iOS 26.0+，**非中国大陆 Apple ID**；iPhone（iPad/Android 另列可选）。
- 总耗时：**P0 约 90–100 分钟**（16 项全做）；**P1 约 20 分钟**（可选）。若只有 60 分钟，用文末“60 分钟最小子集”；按 P0-01 → P0-16 顺序；可中断，但每条记录 ID/结果。
- 不变式：**只用一次性测试 gateway + canary 测试数据**；不碰生产服务/数据；不把密码/token/私人对话发到聊天或日志；不抓包/不 MITM/不录屏含隐私的通知。

## 0. 测试前准备（由执行方在电脑上做，用户不需要动手）

> 这些准备不算“用户步骤”；目的：把用户操作压到最少。所有命令按实际 Hermes 安装/OS 调整。

### 0.1 测试环境（隔离）

1. 起一个**一次性测试 gateway**（独立机器/容器/独立 `HERMES_HOME`，独立 profile），不要用生产 agent 的会话/记忆/密钥。记下：
   - 实例 A：自建 gateway，HTTPS 通过 Tailscale Serve 或 Cloudflare Tunnel；Webapp 监听 `127.0.0.1:9120` 或按隧道配置。
   - 实例 B（若测多服务器）：第二台自建 gateway（独立端口/HERMES_HOME），或临时 Hermes Cloud 测试实例（需额度；可不测）。
   - 用 Nous Portal OAuth 注册 `https://<host>`（`hermes webapp register --public-url ...`），确认 `hermes webapp --status` 显示 Serving/Running。
2. 测试 agent：
   - `NHK Tester`（主测）：配头像、2 个技能、1 条记忆、1 个 MCP/插件（可选）。
   - `NHK Helper`（副测）：用于群聊/子智能体/多 agent 切换。
   - 群聊 `NHK Group`（Tester + Helper）。
3. 测试数据（全部放 `/tmp/nhk-fixture/`）：
   - `canary.txt`：内容 `NHK-<runid>`（唯一字符串，用于日志关联）。
   - `photo.heic`（或无法生成 HEIC 时用 `photo.jpg`，另附一张 HEIC 让用户从相册选）、`photo2.jpg`。
   - `doc.pdf`、`archive.zip`（约 3 MB）、`clip-3mb.mp4`、`clip-12mb.mp4`（若制作麻烦，用手机拍 10 秒视频代替）。
   - `readme.md`、`table.csv`（测试预览）。
4. 测试网关配置（仅测试环境）：
   - 通知配对用 connector 插件：`hermes-mobile-app-connector` 已安装并启用（`hermes plugins list`）。
   - 审批：准备一个会触发审批的**无害命令**（如 `touch /tmp/nhk-approval-<runid>`；在测试 gateway 把 `approvals.mode` 设为 `smart`/`ask`，或配置测试规则命中 terminal）。不要用 `rm -rf`、`sudo` 破坏系统。
   - 若测 sudo：测试主机上存在需密码的 sudo 用户；准备 `sudo -k id`（只读）；记录是否会推 “Password needed”（#175428）。
   - 定时：准备一个每 2 分钟输出 `NHK-<runid>` 的 routine；投递目标选当前会话/Inbox（按测试环境支持）。
   - 子智能体：准备 20 秒延迟的只读任务（如“等待 20 秒后读取 canary.txt”）。
   - 语言：初始 `display.language=en`；P0-14 再切 `zh` 测服务端静态字符串，测完恢复。
   - 关闭/隔离生产 cron/推送，避免干扰。

### 0.2 日志采集（开始前启动，统一时间戳）

```bash
# 记录环境（只读）
date -u +"%Y-%m-%dT%H:%M:%SZ"
hermes gateway status
hermes webapp --status
hermes plugins list
hermes logs list

# 建议单独终端/tmux 采集（示例；按实际日志名）
RUN=nhk-$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p ~/nhk-run/$RUN && chmod 700 ~/nhk-run/$RUN
echo "=== NHK run $RUN started $(date -u +%FT%TZ) ===" >> ~/nhk-run/$RUN/markers.log
hermes logs agent   -f >> ~/nhk-run/$RUN/agent.log 2>&1 &
hermes logs gateway -f >> ~/nhk-run/$RUN/gateway.log 2>&1 &
hermes logs gui     -f >> ~/nhk-run/$RUN/gui.log 2>&1 &
hermes logs errors  -f >> ~/nhk-run/$RUN/errors.log 2>&1 &
# Linux systemd 服务；macOS 用 tail -f ~/Library/Logs/hermes-agent.log；Docker 用 docker logs -f <container>
journalctl --user -u hermes-agent -f >> ~/nhk-run/$RUN/service.log 2>&1 &
```

- 若 gateway 用 `hermes gateway run` / 前台启动，其 stdout/stderr 也重定向到 `service.log`；Docker 用 `docker logs`；容器内 per-agent 日志 `${HERMES_HOME}/logs/gateways/<profile>/current`。
- 推送/connector：记录 `hermes logs gateway` / `hermes logs --component gateway` 与插件自身日志中的 **kind、HTTP 状态、message_id、filtered/sent** 元数据；**不记录正文/preview**。
- 认证：不抓浏览器 HAR/不抓包；只记服务端 request id/状态码/错误码，脱敏后保存。
- 测试期间每完成一个 P0 步骤，在 `markers.log` 写一行 `P0-xx 开始/结束 时间`，方便对日志。

### 0.3 日志采集后的收尾

```bash
hermes logs --since 2h --level WARNING > ~/nhk-run/$RUN/warnings.log
hermes sessions list > ~/nhk-run/$RUN/sessions.txt     # 只取元数据，不导出正文
# 按需要：hermes logs --session <id>、hermes logs gateway -n 2000、hermes logs gui -n 2000
```

- 只读查看 `~/.hermes/state.db` 的会话元数据（id/source/时间/消息数）；**不要 select 正文/工具输出**。
- 屏幕截图：只拍关键状态（首屏/连接/设置/通知/Live Activity/渲染差异）；使用测试数据，不含个人会话；存 `~/nhk-run/$RUN/shots/`（700）。
- 完成后先脱敏，再把结论写入 `05-open-questions.md` 对应条目；原始日志不进入 git、不发给第三方。

## 1. 用户操作记录表（P0 必测）

> 点击路径以 **1.0 英文界面可见文字**为准；不同构建按钮位置可能变化。记录时写“实际看到的标签/位置”，不要猜。每步先看界面，再操作；遇到弹窗权限先选允许（测试机），并记录系统弹窗文字语言。

| ID | 操作路径（点击位置/输入） | 观察/采集目标 | 回答的未知/冲突 | 预计 |
|---|---|---|---|---|
| P0-01 | 打开 App；记录首屏；看“关于/设置”；系统语言保持当前（先记下） | App 版本/build、首屏文案、是否有“这是 gateway 远程端”的说明、是否有语言项、登录入口；截图 | #173564 首屏解释；#148341 无 Language；版本 1.0 | 2 min |
| P0-02 | 首屏底部 **Connect to a Self-Hosted Server** → **Direct** 输入 `https://<host>`（**无端口**）→ **Connect** → 观察 Method 是否自动切 **Browser** → 浏览器登录 Nous 测试账号 → 回来选 agents（Tester/Helper）→ 完成 | 每屏文案、Method 切换、登录耗时、agent 选择器、成功后首页；失败时错误文案；截图 | 首次连接流程是否顺；OAuth 回调；多 agent 选择；#172526/#171887 | 8 min |
| P0-03 | 错误路径：① 地址加 `:9120` 再连；② 输错 host；③ 浏览器登录页取消/返回；④ 若可，切飞行模式后重试 | 是否明确拒绝/解释；是否卡死；重试/返回路径；截图 | 错误分类与恢复；#174900/#175200；URL 无端口提示 | 5 min |
| P0-04 | 添加第二个自建实例（若已备好）→ 回首页/会话列表 → 在两个实例间切换 → 看会话列表/agent 设置页 | 两个实例的 agents 是否都出现（#171838）；当前实例是否显著（#175740）；会话列表是否标实例（#172707）；同名 profile 是否混淆（#171519）；截图 | 多服务器、实例切换、连接状态 | 6 min |
| P0-05 | 首页/会话列表：新建对话（从首页、agent、项目各试一次）；发 `NHK-<runid>`；返回；看分组/筛选/排序；若有搜索框输入 `NHK`；看项目视图空项目；看 cron 会话是否混入 | 新建落到哪；列表行状态/计时；筛选是否持久（杀进程重开）；搜索是否存在/范围；空项目是否显示；cron 是否淹没；截图 | B4/B5/B6：新建/搜索/筛选/空项目/cron | 7 min |
| P0-06 | 在 Desktop/Web 打开同一会话，发 `from-desktop`；手机看是否实时出现；手机发 `from-phone`，Desktop 看；把手机杀进程/锁屏 15 秒再开；再发一条 | 是否实时同步、是否补漏、是否重复、是否错会话；#174207/#173926/#165023；截图 | 跨端同步、断线对账、重复消息 | 5 min |
| P0-07 | 让 agent 在一条回复里输出：Markdown 标题/列表/链接 + 表格 + 代码块（Swift/Python）+ 原位图片；再打开一个 300+ 消息长会话；先隐藏 tool/thinking 再滚动 | 表格是否可读/横向滚动；代码是否高亮/可复制；图片是否原位；长会话打开耗时/是否黑屏；截图 | C1–C3/C9/C11；#173277/#156814/#174644/#153276 | 6 min |
| P0-08 | 让 agent 做一个 30–60 秒的慢任务（边输出边调工具）；观察流式/工具卡/思考；中途点 **Stop**；再起一个任务，切后台/锁屏 20 秒后回来；切飞行模式 10 秒再恢复 | 是否逐 token/分块；工具状态/计数；Stop 后服务端是否停；后台是否继续；恢复后是否补齐/重复；Working/Thinking 是否卡住；截图 | C4/C5/C6/D1/D6、假状态 | 7 min |
| P0-09 | 触发工具调用：读取 `/tmp/nhk-fixture/canary.txt`、列目录；在设置里找“显示工具调用/思考”开关并切换；看长工具会话 | 是否显示工具名/参数/结果/耗时；能否折叠/隐藏；隐藏后是否还有消息可读；是否泄露路径/token；截图 | C5/C6；#174644；敏感信息 | 4 min |
| P0-10 | 触发审批：运行会要求审批的无害命令；在 App 内看审批卡（Allow once/Always allow/Deny）；等推送；点推送看能否审批；再触发 clarify（让 agent 调用 clarify 问二选一）；中途锁屏/重连再答；若有 sudo 配置，运行 `sudo -k id` 看是否有“Password needed”/遮罩卡 | 审批卡字段/按钮/超时；推送是否到；通知内能否操作（#172427/#174503）；clarify 回答是否进历史（#171318）；重连是否变 undelivered（#144159）；sudo 遮罩（#175428）；截图 | 审批/通知内操作/sudo/clarify | 7 min |
| P0-11 | Settings → Notifications → Instances → 测试实例 → 允许通知 → **Set up notifications**；看状态卡（THIS DEVICE/PLUGIN/SERVER PLATFORM）；逐项看 Notify Me About/Message Sources/Sub-agent/Send Test；锁屏后让 agent 回复/审批；在通知上尝试回复/批准；分别从冷启动/后台/前台点通知 | 状态卡是否稳定（#174580/#173161）；四类通知是否都到；锁屏预览是否无正文/无操作；通知内回复/审批是否可用；点开是否到正确会话/消息（#174456/#174729）；重复/漏推；截图 | G1–G5：通知、E2E、锁屏、通知内操作、深链 | 7 min |
| P0-12 | 让两个 agent 同时做 60 秒任务；锁屏看 Live Activity/灵动岛；切回 Home/展开；等结束；点 Live Activity | 是否出现；显示哪些 agent/计数/时间；是否泄露名字/文本；结束是否收尾；图标/头像（#175262）；卡 “Thinking · 0 tools”（#158390）；截图/录屏（仅测试数据） | G6：Live Activity/灵动岛 | 4 min |
| P0-13 | Live voice：开始通话，说“请读 canary 文件”，观察“Your turn/思考/回复”；静音/打断/结束；锁屏/切 App 试一次。语音消息：录一条中文“测试语音输入，标点符号”，发送；看是否自动转写/播放/转写失败提示；键盘听写中文；让 agent 的回复用 TTS/看是否有 Listen/朗读 | Live voice 是否正常/后台限制；语音消息是否转写（#171603/#171166）；中文标点（#171657）；TTS/Listen 是否存在（#175398/#174463）；权限弹窗文字；截图 | F1–F4/F9：语音、STT、TTS、锁屏 | 8 min |
| P0-14 | 附件/分享：从相册选图（含 HEIC）/拍照/多选；从 Files 选 PDF/zip/3 MB 视频/12 MB 视频；粘贴图片（若可）；从 Safari/照片/Files 用系统分享表单找 Hermes；给 agent 发 `@附件` 并确认模型是否收到 | 是否有 Hermes 分享入口/能否选目标会话/新建（#172193/#171322）；上传进度/大小限制/失败（#174811/#172108）；图片是否进 prompt（#155025）；历史图片是否缩略图（#172311）；截图 | F5–F8：附件、分享扩展、大小限制 | 7 min |
| P0-15 | 设置巡检：Settings 各分区；agent 页（Model/Providers/Skills/Connections/Projects/Routines/Artifacts）；新建 agent/改头像；模型选择/推理强度；MCP/插件/API key/config；Memory 查看/编辑；Device Access 配对/权限；Face ID 开关 | 是否有 Language（#148341）；模型每会话（#171919）；Skills/MCP/Plugins/Config 屏（`[AS]`）；Memory 是否可编辑（#171322）；Device Access 是否启用/16 工具（文档冲突）；Face ID；截图 | E1–E14、Device Access、中文 UI | 9 min |
| P0-16 | 简体中文冒烟：iPhone 设置 → 通用 → 语言与地区 → 简体中文（或 App 语言若支持）；重开 App；看首屏/设置/通知/权限弹窗/分享扩展；测 `display.language=zh` 时服务端审批/通知文案；切回英文 | App 是否有中文/是否只有英文；系统弹窗是否中文；通知/推送是否中文；日期/数字格式；是否出现半汉化；#148341/#171322 | G9：简体中文现状与缺口 | 4 min |

> P0 表内估时相加约 95 分钟（含记录/截图缓冲）。优先保证 P0-10（审批/通知内操作）、P0-02（首次连接）、P0-14（分享）、P0-15（Device Access/i18n）、P0-12（Live Activity）、P0-16（中文）。其余可留到 P1/下次。

## 2. P1 可选（约 20 分钟）

| ID | 操作 | 观察 | 目的 |
|---|---|---|---|
| P1-01 | 建/改/暂停/立即运行/删除一个 routine；等一次投递 | 创建入口/自然语言/时区/投递目标/历史/推送 | D9/D10；#174632/#172381 |
| P1-02 | 让 agent `delegate_task` 20 秒任务；看子 agent 状态/完成推送 | 子 agent 行/推送/后台/失败 | D8；#173255/#171878 |
| P1-03 | Device Access：给 Tester 授予 Calendar/Reminders（或 Health/Contacts，按意愿）；让 agent 查“NHK 测试日历”；缩小/撤销权限后再查 | 是否出现授权/是否可用/撤销是否立即生效/请求是否取消 | E9 冲突；`[TOOLS]` |
| P1-04 | Siri/快捷指令/控制中心/操作按钮：添加快捷指令“开始对话/实时语音”，从锁屏/主屏触发 | 是否出现 Hermes 快捷指令/启动到哪里/权限 | G7 |
| P1-05 | 通知逐类开关：分别触发 Agent Reply/Approval/Question/Automation/Gateway Status/Sub-agent；关闭再开；Desktop Messages 切 Only when I'm away | 是否按开关生效/分类是否错/重复 | G2；#175343/#174157 |
| P1-06 | 离线/重连/版本：飞行模式发消息；恢复；杀 gateway 再起；若有旧版/TestFlight 对比 `409` | 未送达/重试/重复/首页状态/升级提示 | A18/A20/C7 |
| P1-07 | iPad（若有）：打开同一账号；检查布局/按钮/键盘/横竖屏；iPhone 发消息 iPad 看 | 按钮无响应（#174387）/崩溃（#174646）/连续性（#161128） | G8 |
| P1-08 | 账户：Switch account/退出/重登；商店是否隐藏；Restore Purchases（不实际付款）；删除账户页（**不确认**） | 两 Nous 账户/Hide My Email；商店隐藏；7 天提示 | E11/E12 |
| P1-09 | App Store 页：美国区/香港区/中国区分别查；记录版本、语言、截图、隐私标签 | CN 区不可见；zh-Hans 无；元数据 | 商业化/地区前置 |
| P1-10 | 让 agent 输出含 LaTeX/表格/长代码/插件块的回复（若可） | 降级/乱码/黑屏 | C10；未知 block |

## 3. 结果记录模板

每项一行（写入 `05-open-questions.md` 或单独 `device-run-<date>.md`）：

```text
[P0-xx] 结论：通过 / 失败 / 部分 / 未测
- 设备/系统/App 版本：
- 实例/连接方式：
- 实际路径/按钮：
- 观察：
- 服务端日志证据（文件+行号/request id）：
- 关联 Issue/文档：
- 截图文件：
- 后续动作：
```

## 4. 服务端日志采集点（清单）

| 目标 | 位置/命令 | 采集内容 | 注意 |
|---|---|---|---|
| App/gateway 全量活动 | `hermes logs agent -f`、`~/.hermes/logs/agent.log` | API 调用、工具分发、session 生命周期 | 可能含消息片段；按需脱敏 |
| 网关/平台/推送/消息分发 | `hermes logs gateway -f`、`gateway.log` | 平台连接、消息分发、webhook、推送适配器状态 | 保留 kind/status/message_id，删正文 |
| Webapp/WebSocket/PTY/面板 | `hermes logs gui -f`、`gui.log` | 仪表盘/WebSocket/PTY 事件 | 对连接/重连/401 循环有用 |
| 错误 | `hermes logs errors -f`、`errors.log` | warning/error 子集 | 先看这个 |
| 服务管理器 | `journalctl --user -u hermes-agent -f`（Linux）；`~/Library/Logs/hermes-agent.log`（macOS）；`docker logs -f` | 进程启动/退出/崩溃/重启 | 含完整 stdout/stderr，重点脱敏 |
| 网关状态 | `hermes gateway status`；`hermes webapp --status` | 是否运行、Serving/Unavailable/失败原因 | 与 App 首页状态对照 |
| 插件/连接器 | `hermes plugins list`；connector 日志 | `hermes-mobile-app-connector` 是否安装/启用/版本；推送配对/发送状态 | 不记录 install key |
| 会话元数据 | `hermes sessions list`；只读 state.db 元数据 | session id/source/时间/消息数/状态 | **不导出消息正文/工具输出** |
| 诊断 | `hermes doctor` | 配置/认证/网络/插件健康 | 输出可能含路径/邮箱；脱敏 |
| 启动/升级 | `~/.hermes/logs/update.log`、`update_receipts/` | 版本偏斜排查 | 若测版本兼容才需要 |
| 推送/Activity | 服务端 push adapter 日志 + App 截图 | kind、HTTP 结果、filtered/sent、message_id、Live Activity 快照计数 | 不抓 APNs 原始 payload 正文；不记录 token |

## 5. 脱敏与合规要求（硬约束）

**绝不采集/不记录**
- 密码、sudo 密码、API key、OAuth authorization code/token、Cookie、Bearer、refresh token、`HERMES_MOBILE_PUSH_INSTALL_KEY`、`hmb_`/`hdk_`/`acg_` 前缀 token、APNs device token、完整设备 ID/安装 ID。
- 私人对话/真实工作内容；用 canary 测试数据；日志中出现真实内容就删除该行/整段。
- 抓包原文（tcpdump/Charles/mitm/HAR）、浏览器 localStorage/钥匙串导出、iOS sysdiagnose、完整 `state.db` 备份。
- 含个人信息的截图/录屏；通知锁屏截图若出现真实姓名/内容立即删除。

**必须做**
1. 开始前生成 `RUN` 标记，所有日志/截图/记录带同一 `NHK-<runid>`，便于关联；不把 run id 与真实账号信息放一起。
2. 日志落盘前/后跑脱敏：
   ```bash
   sed -E \
     -e 's/(Bearer|Authorization:|Cookie:|Set-Cookie:)[^ ]*/[REDACTED]/g' \
     -e 's/(hmb_|hdk_|acg_)[A-Za-z0-9._-]+/[TOKEN]/g' \
     -e 's/(api[_-]?key|token|password|secret|install[_-]?key)([=: ]+)[^ ,;]+/\1\2[REDACTED]/Ig' \
     -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[EMAIL]/g' \
     input.log > redacted.log
   ```
   然后**人工抽查**：任何带消息正文、工具输出、路径、Authorization 的行删除或替换；脱敏后仍可能残留，不放心就整段不要。
3. 目录权限：`~/nhk-run` 700，文件 600；不提交 git；不放进共享盘；测试结束 14 天内删除原始日志（保留脱敏后的结论即可）。
4. 账号：尽量用一次性测试 Nous 账户；若用个人账户，**不要在聊天/日志里出现邮箱、密码、验证码**；登录只在浏览器/系统界面完成，不要口述给执行方。
5. 屏幕截图：只用测试会话/测试 agent；通知/实时活动截图只保留状态文字，必要时打码；不拍通讯录/健康数据。
6. 结论先写入 `05-open-questions.md`；原始日志只留本地，报告只引用脱敏后的行号/request id/时间。
7. 不把测试结果外推成“官方缺陷”——写明“2026-xx-xx，App 1.0，iOS x，自建 gateway x，样本 1 台”。

## 6. 预计耗时与优先级

- **P0 必测**：约 90–100 分钟（含操作与记录；不含准备）。优先：P0-02 首次连接 → P0-10 审批/通知内操作 → P0-14 分享/附件 → P0-15 设置/Device Access/i18n → P0-12 Live Activity → P0-16 中文。
- **P1 可选**：约 20 分钟；时间不够先做 P1-03（Device Access）、P1-05（通知开关）、P1-01（Routines）。
- **60 分钟最小子集**（约 54 分钟）：P0-02 首次连接（8）→ P0-04 多服务器（6）→ P0-05 列表/新建/搜索（7）→ P0-06 跨端同步（5）→ P0-07 渲染（6）→ P0-10 审批/追问（7）→ P0-11 通知（7）→ P0-12 Live Activity（4）→ P0-16 中文（4）。覆盖最关键的公开冲突/空白；Device Access/附件/语音留到全量或下次。
- **若只能给 35–40 分钟**：P0-02、P0-10、P0-12、P0-14、P0-15（五条覆盖连接、审批、Live Activity、分享、Device Access/i18n）。
- **不需要测**：真实付款/订阅退款、删除账户最终确认、生产 gateway、健康敏感数据（可选）、非官方客户端。
