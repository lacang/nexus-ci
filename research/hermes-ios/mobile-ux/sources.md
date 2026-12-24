# 来源与快照记录

- 抓取时间：2026-12-25（Asia/Shanghai；UTC 2026-12-24/25）
- 抓取方式：公开 HTTP GET / curl；未登录、未带凭据；未抓包、未下载 IPA、未访问用户数据、未读取源码树。
- 本地快照：`raw/`（文档 Markdown、llms-full、App Store JSON/HTML/文本、Release JSON、Issue JSON、官方截图）；`tracking/snapshots/20261224/`（上游跟踪脚本基线）。

## 1. 官方文档（`raw/docs/` 有 Markdown 快照）

| 代号 | URL | 用途 |
|---|---|---|
| M | https://hermesagent.com/docs/user-guide/mobile | 移动端安装/连接/通知/FAQ/限制 |
| AUTH | https://hermesagent.com/docs/user-guide/features/webapp-auth | OAuth/OIDC/session token/basic、fail-closed、native bearer |
| TOOLS | https://hermesagent.com/docs/user-guide/features/tools#phone-access-through-hermes-mobile | 手机访问、16 个 mobile_device 工具、权限/隐私/异步 |
| TREF | https://hermesagent.com/docs/reference/tools-reference#mobile_device-toolset-hermes-mobile-plugin | 工具清单/Reminders iOS only |
| LANG | https://hermesagent.com/docs/user-guide/features/language-packs | 17 语言、CLI/TUI/Desktop 覆盖、插件校验 |
| SESS | https://hermesagent.com/docs/user-guide/sessions | 会话模型、多端同会话、搜索/管理 |
| AGENTS | https://hermesagent.com/docs/user-guide/bot-mode | 多智能体、群聊、roster |
| PROFILES | https://hermesagent.com/docs/user-guide/profiles | agent=独立 home |
| SKILLS | https://hermesagent.com/docs/user-guide/features/skills | 技能 |
| MCP | https://hermesagent.com/docs/user-guide/features/mcp | MCP |
| PLUGINS | https://hermesagent.com/docs/user-guide/features/plugins | 插件 |
| CRON | https://hermesagent.com/docs/user-guide/features/cron | 定时任务 |
| VOICE | https://hermesagent.com/docs/user-guide/features/voice-mode | 实时语音 |
| TTS | https://hermesagent.com/docs/user-guide/features/tts | 文字转语音/语音消息转写 |
| VISION | https://hermesagent.com/docs/user-guide/features/vision | 视觉/图片 |
| KANBAN | https://hermesagent.com/docs/user-guide/features/kanban | 看板 |
| MEM | https://hermesagent.com/docs/user-guide/features/memory | 记忆 |
| CONFIG | https://hermesagent.com/docs/user-guide/configuration | 配置/`ws_orphan_activity_stale_s`/日志 |
| SEC | https://hermesagent.com/docs/user-guide/security | 安全模型 |
| DESKTOP | https://hermesagent.com/docs/user-guide/desktop | Desktop/Webapp 对照、搜索/语音/富文本 |
| SSH | https://hermesagent.com/docs/developer-guide/gateway-ssh-clients | SSH 客户端契约（含 mobile SSH mode 说明） |
| CROSS | https://hermesagent.com/docs/user-guide/multi-connection-desktop | 多机器/多连接（Desktop） |
| — | https://hermesagent.com/docs/llms.txt | 全站索引（快照 `raw/docs/llms-full.txt` 约 7.84 MB；跟踪快照 `docs_llms_index.txt`） |

- 文档 Markdown 通过 `https://hermesagent.com/docs/<path>.md` 获取；与渲染页内容一致（个别页面 404 已忽略）。
- 官方 `/mobile`：https://hermesagent.com/mobile（功能卡片：Chat、Routines、Connections、Providers、Machines、Nous Portal；截图 alt 文本用作 UI 证据）。

## 2. App Store 公开元数据

| 项 | 值（2026-12-25 抓取） |
|---|---|
| 页面 | https://apps.apple.com/us/app/hermes-agent-by-nous-research/id6807440627 |
| iTunes Lookup | https://itunes.apple.com/lookup?id=6807440627&country=us |
| 名称 | Hermes Agent by Nous Research |
| 开发者/卖家 | Nous Research / Nous Research Inc |
| Bundle | `ai.nousresearch.hermes.mobile` |
| 版本 | 1.0（releaseDate 2026-12-16；currentVersionReleaseDate 2026-12-16T14:17:41Z） |
| 最低系统 | iOS 26.0（iPadOS 26.0；兼容性页还列出 macOS 26 Apple M1+/visionOS 26，但页面写“Designed for iPad. Not verified for macOS.”） |
| 语言 | `languageCodesISO2A=['EN']`；App Store 页面 Languages = English |
| 大小/价格/分级 | 125.9 MB；Free + In-App Purchases；9+（Infrequent/Mild Profanity or Crude Humor） |
| 评分 | 4.7/5，约 200 条评分（iTunes 201；页面 205；快照不同端点略有差异） |
| 截图 | 6 张 iPhone + 6 张 iPad（官方图 URL 在 `raw/itunes_lookup_us.json`；本地下载 `raw/screenshots/`，仅证据留存） |
| 地区 | 美国/香港/台湾/新加坡有；**中国区 `resultCount=0`**（`raw/itunes_lookup_*.json`；官方 M 文档也写 Mainland China on iOS 不可用） |
| 产物 | `raw/itunes_lookup_us.json`、`raw/appstore_us.html`、`raw/appstore_us_text.txt`；CN/港/台/新查询在 `tracking/snapshots/20261224/appstore_*.json` |

- 版本历史：iTunes Lookup 只返回当前版本 1.0；`releaseNotes=None`。未获取到独立 1.0.0 版本说明（App Store 页面无 What’s New 文本）。
- 隐私标签（App Store 页面文本）：Data Used to Track You（Identifiers、Usage Data）；Data Linked to You（Analytics: Device ID、Product Interaction）；Data Not Linked to You（Analytics: User ID；Diagnostics: Performance Data、Crash Data）；开发者声明、Apple 未验证。页面另声明隐私政策 https://portal.nousresearch.com/privacy。

## 3. Release Notes / 官方站点

| 来源 | URL | 记录 |
|---|---|---|
| GitHub Releases | https://github.com/NousResearch/hermes-agent/releases | 快照 `raw/gh_releases.json`（40 条，截至 2026-12-24） |
| v1.1.0 | https://github.com/NousResearch/hermes-agent/releases/tag/v1.1.0 | 2026-12-23；Transfer to Hermes Cloud、Notifications tray 含 Hermes Mobile QR、push 保持、iPhone HEIC 粘贴 |
| v1.0.6 | https://github.com/NousResearch/hermes-agent/releases/tag/v1.0.6 | 2026-12-16；修 Hermes Cloud 移动推送（Team Gateway/relay） |
| v1.0.0 | https://github.com/NousResearch/hermes-agent/releases/tag/v1.0.0 | 2026-12-08；Hermes Mobile connector 在 0.23.6+ 默认安装（push + calendar/reminders/health/location 工具） |
| 官方 Mobile 页 | https://hermesagent.com/mobile | 功能卡片/截图 alt；下载入口 |
| Nous 博客 | https://nousresearch.com/blog | 有“Hermes Mobile is now live on iOS and Android”横幅链接到 `/mobile`；未找到独立长文 |
| Nous Releases | https://nousresearch.com/releases | 同上 |
| 更新日志（文档） | https://hermesagent.com/docs/llms.txt | 跟踪新增页面 |

- 注意：v1.0.0 Release Notes 写的是 **Hermes 0.23.6+（服务端）** 默认安装 connector，不是 App 版本；App 版本是 1.0（2026-12-16）。两者不要混。

## 4. 公开 Issue（2026-12-25 快照）

- 搜索：`repo:NousResearch/hermes-agent "Mobile" in:title is:issue` → `total_count=387`；按创建时间倒序分页抓取全部 387 条到 `raw/gh_issues_mobile_all.json`；`tracking/snapshots/20261224/issues_mobile.txt` 为前 100 条标题（跟踪脚本单次只取 100 条）。
- 分类统计：187 bug、107 feature、93 其他（基于标题 `[Bug`/`[Feature` 前缀的粗略统计）。
- 关键 Issue 详情：`raw/gh_issue_details.json` 及后续逐个抓取（148341、171322、173564、172707、171199、171838、174076、175110、175205、175141、175428、174645、174644、175343、173966 等）。
- 引用格式：`[GH-编号]` → `https://github.com/NousResearch/hermes-agent/issues/编号`。
- 免责声明：Issue 是用户/贡献者公开反馈，不代表官方确认；状态/标题可能变化。Issue 中出现的第三方客户端（如 `Hy4ri/hermes-mobile`、`2winter-dev/iHermes`、`hermes-conduit`）仅作需求/行为参考，不当作官方。

## 5. 未使用/排除的来源

- 未下载 IPA、未解包 App、未读取 iOS 源码树（另一执行单元负责源码/协议/许可证审计）。
- 未抓取用户数据、未登录 App/Portal、未绕过付费墙或 DRM、未抓包/MITM。
- 未将第三方客户端/博客/社区文章当官方证据；公开 Issue 只作反馈/缺口信号。
- App Store 评论正文未逐条采集（只取评分/数量）；如需评论主题分析，另做公开评论抽查并标注样本偏差。

## 6. 快照校验（可选）

```bash
cd /opt/data/nexus-hermeskit-research/mobile-ux
sha256sum raw/docs/llms-full.txt raw/itunes_lookup_us.json raw/gh_releases.json raw/gh_issues_mobile_all.json
```

- 原始页面快照未做完整 WARC 归档；关键事实均给出 URL + 抓取日期；如 URL 内容变化，以抓取日为准并在 `05-open-questions.md` 标注。
