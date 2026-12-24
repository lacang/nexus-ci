# 每三天低成本上游跟踪建议

- 频率：每 **3 天**一次，单次 10–15 分钟；由一人负责，结果写入 `tracking/CHANGELOG.md`。
- 原则：只抓公开页面/公开元数据，不带凭据、不登录、不抓用户数据；只记录“变了什么 + 是否影响 M1/M2 + 下一步”。
- 工具：`tracking/check_upstream.sh`（无凭据；抓取→存快照→与上次 diff→列出变化）。首次运行生成基线；之后每 3 天运行一次。
- 注意：GitHub 未认证 API 有速率限制（搜索约 10 次/分钟、核心 API 60 次/小时）；脚本单个查询/次运行即可；失败不重试风暴，下次再看。

## 1. 必看来源（按优先级）

### A. 官方文档（最高信号）
| 页面 | URL | 看什么 |
|---|---|---|
| Hermes Mobile | https://hermesagent.com/docs/user-guide/mobile | 连接步骤、支持系统/地区/语言、通知类别、FAQ、Device Access 说法、故障排查 |
| Mobile（Markdown 源） | https://hermesagent.com/docs/user-guide/mobile.md | 与页面同内容；适合 diff |
| Webapp Auth | https://hermesagent.com/docs/user-guide/features/webapp-auth | 登录方式/OAuth/OIDC/session token/basic、native bearer、fail-closed |
| Tools（Phone access） | https://hermesagent.com/docs/user-guide/features/tools#phone-access-through-hermes-mobile | `mobile_device` 工具、授权、隐私、过期/异步 |
| Tools Reference | https://hermesagent.com/docs/reference/tools-reference#mobile_device-toolset-hermes-mobile-plugin | 16 个工具、iOS/Android 差异 |
| Language Packs | https://hermesagent.com/docs/user-guide/features/language-packs | 语言覆盖是否新增 Mobile；zh/zh-hans 规则 |
| Agents / bot-mode | https://hermesagent.com/docs/user-guide/bot-mode | 多智能体、群聊、roster、移动端是否被纳入 |
| Sessions | https://hermesagent.com/docs/user-guide/sessions | 多端同会话、同步、搜索/管理 |
| 全站索引 | https://hermesagent.com/docs/llms.txt | 新增页面（尤其 mobile/i18n/push/notifications） |
| 全量文本 | https://hermesagent.com/docs/llms-full.txt | 只在索引显示新增页或重大更新时查；文件约 7.8 MB，建议只做哈希/关键词扫描 |

- 变更触发：Mobile 页新增“Language/中文/Device Access/搜索/通知操作”段落；最低 iOS/地区变化；新增连接方式；通知类别变化；`mobile_device` 工具增删；Language Packs 提及 Mobile；新页面。

### B. App Store（版本/语言/地区/截图）
| 来源 | URL | 看什么 |
|---|---|---|
| App Store 美国区页面 | https://apps.apple.com/us/app/hermes-agent-by-nous-research/id6807440627 | 版本、更新说明、语言、兼容性、隐私标签、截图/预览、评分 |
| iTunes Lookup（美国） | https://itunes.apple.com/lookup?id=6807440627&country=us | 结构化：`version`, `currentVersionReleaseDate`, `minimumOsVersion`, `languageCodesISO2A`, `screenshotUrls`, `releaseNotes`, `price`, `averageUserRating` |
| 中国区可用性 | https://itunes.apple.com/lookup?id=6807440627&country=cn | `resultCount=0` 表示 CN 区无；若变 1，立即评估（重大） |
| 香港/台湾/新加坡 | `country=hk` / `tw` / `sg` | 地区可用性/语言；中文用户路径 |
| Google Play（Android 对照） | https://play.google.com/store/apps/details?id=ai.nousresearch.hermes.mobile | Android 版本/说明；只作跨端对照，不替代 iOS |

- 变更触发：版本号/发布日期/更新说明变化；`languageCodesISO2A` 新增 `ZH`（或 App Store Languages 出现中文）；`minimumOsVersion` 变化；截图数量/内容变化；CN 区 `resultCount` 从 0 变 1；隐私标签变化；价格/IAP 变化。
- 每次同时记录：版本、发布日期、最低 iOS、语言列表、截图数、评分/评论数（可选）。

### C. 官方站点 / Release Notes / 博客
| 来源 | URL | 看什么 |
|---|---|---|
| 官方 Mobile 页 | https://hermesagent.com/mobile | 功能卡片、截图 alt、下载/平台、中文/多语言、Device Access 宣传 |
| 官方首页 | https://hermesagent.com/ | 顶部 banner（移动端发布/更新）、下载入口 |
| Nous 博客 | https://nousresearch.com/blog | 移动端发布/更新长文、iOS/Android 公告 |
| Nous Releases | https://nousresearch.com/releases | 版本/产品公告 |
| GitHub Releases | https://github.com/NousResearch/hermes-agent/releases | 版本更新说明中的 mobile/iOS/iPhone/Live Activity/push/i18n |
| Releases Atom | https://github.com/NousResearch/hermes-agent/releases.atom | 轻量订阅；用脚本/阅读器 |
| Release JSON | https://api.github.com/repos/NousResearch/hermes-agent/releases?per_page=20 | 结构化 tag/date/body；脚本抽取 mobile 相关行 |

- 变更触发：Release Notes 出现 `[Mobile]` / `Hermes Mobile` / `iOS` / `iPhone` / `Live Activity` / `Dynamic Island` / `push notification` / `mobile_device` / `i18n` / `Chinese`；新版本号；移动端热修（如 1.0.6 修 push）；最低版本/API 兼容。

### D. 公开 Issue（用户反馈/早期缺陷信号）
| 查询 | URL | 看什么 |
|---|---|---|
| 标题含 Mobile 的 Issue | https://api.github.com/search/issues?q=repo:NousResearch/hermes-agent+%22Mobile%22+in:title+is:issue&sort=created&order=desc&per_page=100 | 新增/关闭；P0/P1；Bug/Feature；重复出现的问题 |
| 标题含 iOS/iPhone | `q=repo:NousResearch/hermes-agent+%28iOS+OR+iPhone%29+in:title+is:issue` | iOS 特有问题 |
| 标题含 i18n/Chinese | `q=repo:NousResearch/hermes-agent+%28i18n+OR+Chinese%29+in:title+is:issue` | 汉化/语言相关 |
| 标题含 push/Live Activity | `q=repo:NousResearch/hermes-agent+%28push+OR+%22Live+Activity%22%29+in:title+is:issue` | 通知/实时活动 |
| 搜索页（人工） | https://github.com/NousResearch/hermes-agent/issues?q=is%3Aissue+Mobile+in%3Atitle+sort%3Acreated-desc | 同上，网页版；无需 API |

- 变更触发：新开 **P0/P1** 的 [Bug][Mobile]/[Mobile]；官方回复/关闭；同一问题在 7 天内出现 ≥3 次；新 Feature 提到“中文/i18n/Share Extension/搜索/Device Access/审批通知”。
- 重点关注既有编号（截至 2026-12-25）：#172427（通知内审批）、#174503（审批推送）、#148341（i18n）、#171322（中文/UX）、#173564（首屏解释）、#175740（首页连接状态）、#175048（未送达重试）、#174729/#174456（通知深链）、#174632（cron 推送）、#175343（gateway status 被过滤）、#175262（Live Activity 头像）、#158390（Activity 停住）、#171603（语音转写）、#172193（Share Extension）、#171838（第二服务器 agents）、#173966（OTA/版本偏斜）。

## 2. 每 3 天操作清单（10–15 分钟）

1. 运行（或手动看）：
   ```bash
   cd /opt/data/nexus-hermeskit-research/mobile-ux
   ./tracking/check_upstream.sh
   ```
   脚本会保存 `tracking/snapshots/<YYYYMMDD>/`，与 `latest` diff，并打印变化文件；详细 diff 在同目录 `*.diff`。
2. 看总结：`tracking/snapshots/<date>/summary.txt`（版本/语言/CN 可用性/新增 Issue/Release 行）。
3. 人工判断（3 问）：
   - 是否改变 M1 功能矩阵的“有/无/冲突”状态？（更新 `01`）
   - 是否改变 P0 待验证/汉化范围？（更新 `05`）
   - 是否需要本周安排真机/源码复核？（写 `tracking/CHANGELOG.md` 的 Action）
4. 写入 `tracking/CHANGELOG.md`：日期、来源、变化、影响、动作、负责人。
5. 如果 App Store 版本变了：同步更新 `sources.md`/`README.md` 的版本快照；检查 App Store 更新说明与语言列表；若新增中文，立即重排汉化优先级。
6. 如果 Mobile 文档改了 Device Access / 通知操作 / 搜索 / 语言：优先复核，别等真机。
7. 如果新 Issue 是 P0：先看是否影响现有结论；不要直接把用户反馈当官方确认。

## 3. 变更触发阈值（直接升级）

- **立即（当天）**：App Store 出现新版本/新语言（尤其 zh-Hans）/CN 区上架；Mobile 文档宣布 iOS 支持中文/Device Access 正式启用/通知内审批；Release Notes 宣布移动端重大功能或最低版本。
- **本周期内**：Mobile 文档新增连接/通知/搜索/语言/设备访问段落；新开 P0/P1 [Mobile] bug；同一问题 3+ 次；官方回复/关闭关键 Issue。
- **观察**：新 Feature 请求、UI 小改动、截图更新、评分波动；记录但不改结论。
- **忽略**：纯 Desktop/CLI 更新、与移动端无关的 provider/catalog 更新（除非影响移动端管理屏）。

## 4. 成本控制

- 不每天看；固定 3 天一次。App Store 版本/文档/Language 列表是 80% 信号。
- 不抓全站；`llms-full.txt` 只看哈希/关键词；不下载 IPA、不抓包、不爬用户数据。
- 不登录、不带 token；GitHub API 未认证即可；如遇限流，跳过该源，下次再看。
- 不把公开 Issue 当“官方承诺”；记录编号 + 日期 + 状态。
- 每次只输出“变化 + 是否影响 + 动作”，不写长报告。

## 5. 变更记录模板（`tracking/CHANGELOG.md`）

```text
## YYYY-MM-DD（第 N 次）
- 来源：Mobile docs / App Store US / CN lookup / Releases / Issues
- 变化：<一句话>
- 影响：M1 功能矩阵 / M2 交互规范 / 汉化 / 真机清单 / 无
- 动作：<负责人/截止日期；或“仅记录，无需动作”>
- 证据：<URL/快照文件/diff 行>
```

## 6. 关键 URL 速查

- Mobile：https://hermesagent.com/docs/user-guide/mobile
- Webapp Auth：https://hermesagent.com/docs/user-guide/features/webapp-auth
- Tools：https://hermesagent.com/docs/user-guide/features/tools#phone-access-through-hermes-mobile
- Tools Reference：https://hermesagent.com/docs/reference/tools-reference#mobile_device-toolset-hermes-mobile-plugin
- Language Packs：https://hermesagent.com/docs/user-guide/features/language-packs
- App Store：https://apps.apple.com/us/app/hermes-agent-by-nous-research/id6807440627
- iTunes Lookup：https://itunes.apple.com/lookup?id=6807440627&country=us
- CN Lookup：https://itunes.apple.com/lookup?id=6807440627&country=cn
- Google Play：https://play.google.com/store/apps/details?id=ai.nousresearch.hermes.mobile
- Releases：https://github.com/NousResearch/hermes-agent/releases
- Atom：https://github.com/NousResearch/hermes-agent/releases.atom
- Issues（Mobile 标题）：https://github.com/NousResearch/hermes-agent/issues?q=is%3Aissue+Mobile+in%3Atitle+sort%3Acreated-desc
- Blog：https://nousresearch.com/blog
- Releases 站点：https://nousresearch.com/releases
```
