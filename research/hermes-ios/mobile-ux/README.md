# Nexus-HermesKit · M1/M2 官方移动端公开资料与体验基线

- 任务：`tsk_f5aeb24acb`
- 快照时间：2026-12-25（Asia/Shanghai）
- 范围：官方 iOS 客户端（Hermes Agent by Nous Research，App Store id `6807440627`）+ 官方文档/站点/Release Notes/公开 Issue；Android 仅在解释跨端差异时引用。
- 方法：只读公开网页、App Store 公开元数据、官方文档 Markdown、GitHub 公开 Release/Issue；不抓取用户数据、不绕过登录/DRM、不下载 IPA、不读取源码树（源码/协议/许可证由另一执行单元负责）。
- 结论标记：**有** = 官方公开资料明确写出/直接展示；**部分** = 官方只覆盖一部分，或仅有公开 Issue 佐证；**无** = 未找到官方公开证据（不代表 App 内没有）；**待验证** = 官方资料互相冲突或只有间接证据；**必须真机** = 仅靠公开资料无法确认。

## 一、结论先行

1. **官方 iOS 客户端确实存在且很新**：App Store 美国区版本 `1.0`，上线 `2026-12-16`，bundle `ai.nousresearch.hermes.mobile`，最低 iOS 26.0，125.9 MB，免费 + 内购，分级 9+，**App Store 元数据仅列 English**。中国区 App Store 查询结果 `resultCount=0`；官方文档也写明 iOS 版不在中国大陆提供（需非 CN Apple ID）。这是一项硬前置条件。
2. **官方定位是 gateway 的远程客户端，不是独立 App**：自建场景必须有一台持续在线的 Hermes gateway，Webapp 监听默认 `127.0.0.1:9120`，通过 Tailscale Serve / Cloudflare Tunnel / TLS 反向代理暴露 HTTPS，并配置 Nous Portal OAuth（或自建 OIDC / deployment session token；basic 仅限隔离局域网，官方不推荐）。Hermes Cloud 则是一键托管路径。没有可达 gateway 时 App 无可用的 agent——这不是故障，但公开 Issue 指出首屏没有解释清楚（#173564）。
3. **官方文案能确认的主干功能**：多服务器（Cloud 与自建并存、统一 agent 列表）、多智能体（名字/头像/技能/记忆）+ 群聊、会话与 Desktop 同步、每会话可选模型、Skills / MCP / 插件 / API keys / 配置文件各有管理屏、Routines 定时任务、实时语音（Live voice）与语音消息、从其他 App 分享链接/照片/视频/文件、锁屏与灵动岛的 Live Activity、Siri/快捷指令/控制中心/操作按钮启动对话或实时语音、Face ID 锁、E2E 加密通知预览。证据主体是 App Store 描述 + 官方 Mobile 文档 + 官方 `/mobile` 页。
4. **公开资料不能确认/存在冲突的核心点**（真机必测）：
   - **通知内审批**：App Store 写“可以直接从通知回复或批准”，但公开 Issue #172427 正请求“无需打开 App 即可回答审批/提问”，且 #174503 报告 smart-approval 审批推送根本没到手机、命令超时。**文案与公开反馈冲突**。
   - **Device Access**：Mobile FAQ 写 Calendar/Health 等“当前未启用”；但 Tools 文档、v1.0.0 Release Notes、移动端插件说明写明 0.23.6+ 默认安装 connector，提供 16 个 `mobile_device` 工具（Calendar / Reminders / Health / Contacts / location / alarms / timers），并要求按 agent 在手机上授权；公开 Issue 也显示 App 内有 Device Access 设置。**官方文档自相矛盾，必须真机确认**。
   - **简体中文 UI**：App Store 只列 English；#148341（open）称移动端无 i18n、Settings 无 Language；#171322 称无 zh-Hans/zh-Hant；官方 Language Packs 文档明确只覆盖 CLI/TUI/Desktop。**移动端汉化需要 App 自身资源层，不能复用服务端 language pack**。
   - **系统分享入口**：App Store 称可从其他 App 分享内容给任意 agent，但 #172193（open）请求 iOS Share Extension，且 #171322 称 Android 分享只能落到 Bot Chat、不能选会话或新建会话。**iOS 分享表单里到底有没有 Hermes、能否选目标会话，必须真机**。
   - **会话搜索**：服务端有 FTS5 与会话检索工具，Desktop/Web 有会话搜索；**未找到移动端会话搜索 UI 的官方说明**，公开 Issue 也没有明确证据。必须真机确认。
   - **首页连接状态**：#175740（open）指出首页（agent/会话列表）不显示当前自建实例是已连接/连接中/离线，只能进设置查看；官方 Mobile 文档也只有排障清单，没有独立“连接诊断”页说明。
   - **版本偏斜**：#173966 称约 25 个移动修复在等 App Store 审核，旧版 App 可能遇到 `409 client_upgrade_required`。移动端更新受商店审核约束，服务端/客户端兼容窗口需要监控。
5. **已知风险不能当“已支持”**：公开 Issue 中大量 [Bug][Mobile]/[Mobile] 条目（2026-11-02 至 2026-12-24，标题含 Mobile 的 Issue 共 387 条，其中 187 bug / 107 feature）暴露：假工作计时、会话列表混入 cron/内部会话、通知点开错会话、失败消息一直钉“Not delivered · Retry”、Live Activity 图标/计数不更新、语音/STT 依赖、Android/iPad 兼容等。它们是**公开反馈，不是官方确认的缺陷清单**，但应进入真机验证和验收标准。
6. **交付物**：见下方“文件清单”。其中 `01` 是逐项功能矩阵，`02` 是交互规范与六类状态模型，`03` 是简体中文术语种子与资源层方案，`04` 是一次性真机清单，`05` 是待验证问题，`06` 是每三天跟踪方案（含可执行的 `tracking/check_upstream.sh`）。

## 二、证据强度说明

- **官方文档**：`hermesagent.com/docs` 的 Mobile、Webapp Auth、Tools、Tools Reference、Language Packs、Sessions、Agents（bot-mode）、Cron、Voice、TTS、Memory、Skills、MCP、Plugins、Kanban、Configuration、Gateway SSH 等页面；快照在 `raw/docs/`，全文在 `raw/docs/llms-full.txt`（7,841,200 字节）。
- **App Store 公开元数据**：`raw/itunes_lookup_us.json`（iTunes Lookup API）、`raw/appstore_us.html`、`raw/appstore_us_text.txt`；6 张官方截图 URL 与下载件在 `raw/screenshots/`（仅作证据留存，不用于再发布/伪造品牌资产）。`tracking/snapshots/20261224/appstore_cn.json` 证明 CN 区无结果（`resultCount=0`）。
- **官方站点**：`hermesagent.com/mobile`（功能卡片与截图 alt 文本）、`hermesagent.com/docs/llms.txt`（全站索引）、`nousresearch.com/blog` / `/releases`（仅确认存在移动端发布横幅，未找到独立移动端长文）。
- **Release Notes**：GitHub Releases `v1.1.0`（2026-12-23）、`v1.0.6`（2026-12-16）、`v1.0.0`（2026-12-08）等，`raw/gh_releases.json`。
- **公开 Issue**：GitHub 搜索 `repo:NousResearch/hermes-agent "Mobile" in:title is:issue` 共 387 条（截至 2026-12-25），`raw/gh_issues_mobile_all.json`；关键 Issue 详情在 `raw/gh_issue_details.json`（部分请求因网络波动未落盘，但标题/编号/日期已保存）。
- **边界**：本文不对 App 实际行为做“已验证”声明；除官方元数据（版本、语言、地区、最低系统）外，功能一律标为“有官方公开证据/待真机”。

## 三、交付文件清单

| 文件 | 内容 | 用途 |
|---|---|---|
| `README.md` | 总览、结论、证据强度、文件清单 | 先读这一页 |
| `01-feature-matrix.md` | 官方移动端功能矩阵初稿（96 项，按连接/智能体会话/对话渲染/任务控制/配置/媒体语音/系统集成/平台本地化分组） | M1 功能清单 |
| `02-interaction-spec.md` | 交互规范初稿：12 条关键流程 + 六类状态模型 + 防重复/防丢任务/防假进度参考做法 + 验收标准 | M2 交互规范 |
| `03-glossary-zh-hans.md` | 简体中文术语表种子、保留英文清单、UI 字符串类别、硬编码/回退风险、String Catalog 方案与检查工具思路、样例译文 | 汉化基线 |
| `04-device-test-checklist.md` | 一次性真机集中测试清单（P0 约 90–100 分钟 / P1 约 20 分钟；附 60 分钟最小子集）、点击路径、测试夹具、服务端日志采集点、脱敏要求 | 若需用户 iPhone 时直接用 |
| `05-open-questions.md` | 待验证问题清单（按 P0/P1/P2 排序，含当前证据与验证方式） | 后续补证/排期 |
| `06-tracking.md` | 每三天低成本上游跟踪建议、URL、触发阈值、变更记录模板 | 持续跟踪 |
| `tracking/check_upstream.sh` | 无凭据的上游抓取+diff 脚本 | 每三天跑一次 |
| `tracking/CHANGELOG.md` | 上游跟踪变更记录（含基线） | 每三天追加 |
| `tracking/snapshots/20261224/` | 首次基线快照（docs/appstore/releases/issues） | 对比基线 |
| `sources.md` | 主要来源 URL 清单与抓取说明 | 审计/复核 |
| `raw/` | 原始公开材料快照（文档 Markdown、llms-full、App Store 元数据/HTML、Release JSON、Issue JSON、官方截图） | 证据留存 |

> 说明：`raw/screenshots/` 与 `raw/appstore_us.html` 仅用于本地证据核对；不要对外发布官方截图/品牌资产，不要在对外材料中伪造官方界面。

## 四、使用建议

- **先看 `01` 的“必须真机”列**，它决定 `04` 的 P0 测试项；冲突项（审批通知、Device Access、分享入口、中文 UI、会话搜索）优先。
- **汉化先定术语与资源层，再改 UI**：`03` 的术语表应作为 String Catalog 的 review 基线；服务端推送文本必须一起定 key/语言契约，否则会出现“App 中文、通知英文”的半汉化。
- **不要把公开 Issue 当官方承诺**：Issue 状态会变；引用时带编号 + 抓取日期（2026-12-25）。
- **不要用真机测试个人生产数据**：用一次性测试 gateway + canary 数据 + 脱敏日志；细节见 `04`。
