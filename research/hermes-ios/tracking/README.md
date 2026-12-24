# Nexus-HermesKit 官方上游巡检（每 3 天）

只读、公开数据、无生产改动。目标是无人值守判断“有没有实质变化”，无变化只留一行，有变化给出兼容影响与候选任务。

## 快速使用

```bash
cd /opt/data/nexus-hermeskit-research/tracking

# 人类可读（无变化一行；有变化输出影响/候选任务）
python3 check_upstream.py

# 机器可读（给调度/Router 解析）
python3 check_upstream.py --json
```

- 首次运行（无 `state.json`）：输出 `BASELINE ...`，写 `state.json`、`snapshots/<ts>_baseline.json`、`BASELINE.md`。
- 之后无变化：只输出一行 `NO_CHANGE ...`，例如：
  `NO_CHANGE 2026-12-24T19:27:04Z hermes-agent=51458a05 stable=v1.1.0 connector=2.0.4 app=1.0 requests=17/20 (11 api/6 raw) ms=19997`
- 有变化：输出 `CHANGED ... priority=high|medium|low`，随后列出变化、影响、候选任务，并写 `snapshots/<ts>_changed.json` 与更新 `state.json`。
- 退出码：0 = 运行完成（无论无变化还是有变化；用 JSON `status` 判断）；非 0 = 参数/致命异常。抓取失败不抛异常，记入 `fetch_errors` 与 `runs.jsonl`；无变化行带 `fetch_errors=N`。

### JSON 字段（`--json`）

```json
{
  "schema": 1,
  "checked_at": "2026-12-24T19:27:29Z",
  "status": "baseline|no_change|changed",
  "priority": "none|low|medium|high",
  "summary": "一行摘要",
  "changes": [{"category": "protocol|release|release-canary|commit|plugin-commit|connector|catalog|docs|appstore|repo|advisory", "severity": "high|medium|low", "title": "...", "detail": "..."}],
  "impact": ["兼容影响要点"],
  "candidate_tasks": ["候选任务建议（不自动执行）"],
  "requests": {"total": 17, "api": 11, "raw": 6, "retries": 0, "budget": 20, "by_source": {}},
  "duration_ms": 20000,
  "snapshot": "/opt/.../snapshots/....json",
  "fetch_errors": [],
  "current": {"hermes_agent_head": "...", "stable_release": "v1.1.0", "connector_version": "2.0.4", "app_store_version": "1.0"}
}
```

`status`：`baseline` 首次建立；`no_change` 全部跟踪项与上次一致；`changed` 至少一项变化。`priority=high` 触发条件包括：疑似 iOS/Swift/移动客户端新仓库、新 high/critical 安全公告、关键协议文件变化、稳定版 Release 变化、connector 版本/`requires_hermes`/openapi 变化、catalog pin/version 变化。

## 监测范围（每次运行，硬上限 20 次 HTTP 尝试）

| # | 源 | 方式 | 判定 |
|---|---|---|---|
| 1 | `hermes-agent` Releases | GitHub API `releases?per_page=10` | 稳定版 tag、canary tag；新 Release 抽取移动端相关行 |
| 2 | `hermes-agent` main HEAD | GitHub API `commits?sha=main` | HEAD sha/日期/标题；变化时可选 compare 列出文件摘要 |
| 3-8 | 关键协议文件 commit | GitHub API `commits?path=...&per_page=1` | `gateway/session_contract.py`、`gateway/session_controls.py`、`tui_gateway/contracts/canonical_sessions.py`、`tui_gateway/contracts/events.py`、`hermes_cli/web_server_chat.py`、`hermes_cli/dashboard_auth/routes.py` |
| 9 | `hermes-official-plugins` main HEAD | GitHub API | 官方插件提交 |
| 10-11 | connector `plugin.yaml` / `openapi.yaml` | raw.githubusercontent.com | 版本、`requires_hermes`、manifest、OpenAPI 版本与内容哈希 |
| 12 | connector 目录条目 | raw `plugin-catalog/hermes-mobile-app-connector.yaml` | pin sha、version、default、requires_hermes |
| 13 | App Store 美区 | `itunes.apple.com/lookup?id=6807440627&country=us` | 版本、发布日期、最低 iOS、语言、bundle |
| 14-15 | 官方文档 | `hermesagent.com/docs/user-guide/mobile.md`、`.../features/webapp-auth.md` | 内容哈希 + 行级 diff 摘要（不存全文到日志） |
| 16 | 组织仓库 | GitHub API `orgs/NousResearch/repos?per_page=100&sort=created&direction=desc` | 新仓库；名称/描述命中 iOS/Swift/移动客户端关键词 → **高优先级** |
| 17 | 安全公告 | GitHub API `security-advisories?per_page=10` | 新 GHSA；high/critical → 高优先级 |
| 可选 | HEAD compare | GitHub API `compare/old...new` | 仅 HEAD 变化且预算剩余时 1 次，列前 40 文件摘要 |

- 每次最多 20 次 **尝试**（含重试）；基础 17 次，HEAD 变化可用 1 次 compare，其余留给超时/429/5xx 重试（单源最多 2 次尝试）。
- 超时 15s（compare 20s）；仅对超时/网络错误/429/5xx 重试，间隔 1.2s/2.5s；预算耗尽即停止并记录 `budget_exhausted`。
- 失败源保留上次状态，不误报“变化”；`fetch_errors` 与 `runs.jsonl` 留痕。
- 组织仓库取“创建时间倒序”首页 100 个：新仓库必然出现在首页；不拉全量以省请求。`sort=created` 与 `per_page=100` 下新增仓库可被发现。
- 未包含：Issue 搜索（由 `mobile-ux/tracking/check_upstream.sh` 负责）、App Store 其他区、Google Play、push relay 服务端（未公开）、真机/抓包。

## 状态与文件

```
tracking/
  check_upstream.py      # 巡检脚本
  state.json             # 最近确认状态（仅 baseline/有变化时更新；无变化保持不动）
  BASELINE.md            # 基线报告
  runs.jsonl             # 每次运行一行：时间/状态/请求数/耗时/错误（无正文、无 token）
  snapshots/             # <ts>_baseline.json / <ts>_changed.json + 文档 diff
  cache/                 # mobile.md / webapp-auth.md 最近内容（公开文档，用于 diff）
  README.md              # 本文件
```

- `state.json` 只存实质观测值，不含“最后运行时间”之类的易变字段，便于验证无变化时状态不动。
- 文档 diff 只在变化时保存到 `snapshots/<ts>_docs_*.diff`，stdout 只展示前 4 行摘要。
- 日志/状态/报告均不含 GitHub token、Authorization 头或任何密钥；token 只在进程内存中用于 API 请求头。

## GitHub token（可选）

- 若 `/opt/data/.github_token` 存在且非空（或环境变量 `GH_TOKEN` / `GITHUB_TOKEN`），脚本仅在向 `api.github.com` 发请求时加 `Authorization: Bearer ...`；不打印、不写文件、不导出给子进程。
- 无 token 也可运行（未认证核心 API 60 次/小时；单次运行 11 次 API，足够）；有 token 时 5000 次/小时，降低限流风险。
- token 文件缺失/不可读时自动回退未认证，不影响巡检。

## 定时接入（不实际改系统 crontab）

由 Router 用现有调度能力设置每 3 天一次；脚本本身不安装定时器、不写 crontab。

- AgentTeams/Router 调度建议：`RRULE:FREQ=DAILY;INTERVAL=3`，目标 `this_session` 或新会话；prompt 示例：
  `运行 python3 /opt/data/nexus-hermeskit-research/tracking/check_upstream.py --json；若 status=no_change 只记 runs.jsonl 并回一行状态；若 changed 按 impact/candidate_tasks 生成兼容影响摘要，不自动升级生产。`
- 若用 cron（由 Router 决定，需单独授权）：`17 9 */3 * * cd /opt/data/nexus-hermeskit-research/tracking && python3 check_upstream.py --json >> /dev/null 2>&1`（`*/3` 按每月 1/4/7… 跳；如需严格 72h 间隔，用 AgentTeams 调度或 systemd timer `OnCalendar=*-*-01/3 09:17` 并配合状态判断）。
- 成功标准：调度器只读 JSON；`status=no_change` 不产生新报告；`changed` 才更新变更记录/候选任务。**不自动升级生产、不修改任何生产 Hermes/天枢配置。**

## 变化判定/优先级

- **high**：iOS/Swift/移动客户端源码新仓库（或既有仓库新命中关键词）；high/critical 安全公告；关键协议文件 commit 变化；稳定版 Release 变化；connector 版本/`requires_hermes`/openapi 变化；catalog pin/version 变化。
- **medium**：Mobile/Webapp Auth 文档变化；App Store 版本/最低 iOS/语言变化；connector `plugin.yaml` 内容变化但版本未变；catalog 非关键字段变化。
- **low**：main HEAD 仅普通提交；canary 变化；官方插件仓库非 connector 提交；非 iOS 新仓库；App Store 发布日期变化。
- 无变化：`status=no_change`，一行输出。

## 与既有资产的关系

- 复用 `../mobile-ux/tracking/check_upstream.sh` 的公开 URL（Mobile/Webapp Auth 文档、App Store US lookup、Release 抽取方式）与每 3 天节奏；**它仍负责**多区域 App Store、中文/语言、Mobile Issues 与 UX 页面 diff，本统一脚本不重复抓 Issue/多区域，以守住 20 次请求预算。
- 复用 `../mobile-ux/06-tracking.md` 的变更阈值/记录模板思路。
- 复用 `../upstream/COMMITS.md` 与 M1 审计基线（hermes-agent `v1.1.0` / `50deabc`、connector `2.0.4`、catalog pin `104633d`）作为语义参照；本脚本首次运行自动建立独立基线（HEAD 已随上游推进到 `51458a05`，稳定版/connector/App Store 仍一致）。
- 现有脚本若继续保留，可只保留 Issues/多区域抓取；统一脚本作为“协议/版本/安全/iOS 源码”主巡检。

## 已知局限与后续

1. 官方 App 闭源：脚本只能监测公开仓库/Release/App Store/文档；App 内部协议行为仍需真机（见 M1 报告 §5.4）。
2. GitHub 未认证限流/偶发网络失败：脚本保留上次状态并记 `fetch_errors`；有 token 更稳。预算耗尽时不会超 20 次。
3. 文档源为 `hermesagent.com/docs/*.md`（公开稳定 markdown）；若站点改路径/下线，会记 fetch error 并保留上次哈希，需人工看 `fetch_errors`。
4. 组织仓库只取首页 100（按创建时间倒序）；不跟踪私有仓库；不枚举每个仓库的 Release，若新 iOS 仓库出现，需人工查看其 Releases。
5. App Store 只查美区版本/最低 iOS/语言；其他区/评分/截图/Issue 由 `mobile-ux/tracking/check_upstream.sh` 补充。
6. 不抓 Issue、不下载 IPA、不抓包、不读取真实用户数据；变更任务建议仅为候选，不自动执行生产变更。
7. 建议节奏：每 **3 天**一次；每次约 17–18 次请求、20–25 秒；发现 high 变化当天人工复核，medium 本周期内复核，low 仅记录。
