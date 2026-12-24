# research/hermes-ios — Nexus-HermesKit 研究资产索引

- 归档日期：2026-12-25（Asia/Shanghai）
- 归档分支：`feat/hermeskit-research`
- 创建基线：`origin/feat/hermes-official-ios-integration` @ `acdf83d7ea188a88d4223b1819dd7802ba83596b`（执行时远端最新；任务单中记录的 `c24565c` 已被主线推进）
- 来源：仓库外 `/opt/data/nexus-hermeskit-research/`（原研究目录保留，不修改）
- 原则：只入仓文档、脚本、脱敏录制与轻量基线；不引入大体积源码快照、App Store 截图/品牌资产、原始 JSON 大数据、凭据或真实用户数据。

本目录中的既有文档（`AUDIT-REPORT.md`、`MODULE-MAP.md`、`TEST-PLAN.md`）由主线的 M5/M3 前置任务产出；本次归档新增 `upstream/`、`client-behavior/`、`mobile-ux/`、`protocol-recordings/`、`tracking/`、`ui-design/`，并重写本索引。

## 1. 固定上游提交与许可证结论

详见 [`upstream/COMMITS.md`](upstream/COMMITS.md) 与 [`upstream/M1-官方源码许可证与协议审计.md`](upstream/M1-官方源码许可证与协议审计.md)。

| 上游资产 | 固定 commit / 版本 | 许可证结论 |
|---|---|---|
| `NousResearch/hermes-agent` main | `50deabc2083cf16e103438ed4bfc3db58cfff0fc` | MIT 正文 + 凭据/分叉附加声明（`LICENSE:1-32`）；GitHub API 因附加声明显示 `NOASSERTION` |
| `NousResearch/hermes-agent` Release `v1.1.0` | `064c0c9df2d1df27a813b5978bcd11fd757dcb2d` | 同上；生产基线版本 v1.1.0 |
| `NousResearch/hermes-official-plugins` main | `4ee5f2e99f354acd93753763439c268fa40af808` | MIT（`LICENSE:1-21`） |
| 官方插件 `hermes-mobile-app-connector` | 版本 `2.0.4`（`plugin.yaml:4`）；catalog pin `104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060` | 仓库根 MIT + `pyproject.toml:6` MIT；无独立 LICENSE 文件 |
| 其他 Nous 公开仓库 | 见 `COMMITS.md` | hermes-labs/example/self-evolution/Bot-Mode 为 MIT；`hermes-e2e-evidence` 无 LICENSE，未复用 |
| 官方 iOS 客户端源码 | 无公开仓库（App Store 版本 `1.0`，bundle `ai.nousresearch.hermes.mobile`，最低 iOS 26.0） | 公开资料/元数据仅作研究引用，不复制官方截图/logo/文案资产 |

保留的许可证原文（仅文本）：

- [`upstream/licenses/hermes-agent.LICENSE`](upstream/licenses/hermes-agent.LICENSE)
- [`upstream/licenses/hermes-official-plugins.LICENSE`](upstream/licenses/hermes-official-plugins.LICENSE)

归属说明：本目录下的研究文档为 Nexus 专项独立笔记，引用/摘录的上游源码、文档、Issue、Release Notes、App Store 元数据版权归原项目/作者；引用处保留来源路径与固定 commit。`research/hermes-ios/` 下的引用不改变上游许可证；不得把上游代码/资产直接再发布。

## 2. 目录与来源映射

| 本目录路径 | 外部来源 | 快照/日期 | 内容 |
|---|---|---|---|
| `AUDIT-REPORT.md` | 主线既有（M5 前置） | 2026-12-24/25 | 现有 iOS 架构与旧 Hermes 板块审计 |
| `MODULE-MAP.md` | 主线既有 | 2026-12-24/25 | NexusHermesKit 模块映射与接入清单 |
| `TEST-PLAN.md` | 主线既有 | 2026-12-24/25 | 测试与 CI 接入建议 |
| `upstream/M1-官方源码许可证与协议审计.md` | `upstream/` | 2026-12-25 | M1 官方源码、许可证、协议规范（§3.12–§3.14 等） |
| `upstream/M1-route-index.md` | `upstream/` | 2026-12-25 | REST/WS 路由、方法、事件索引 |
| `upstream/COMMITS.md` | `upstream/` | 2026-12-25 | 固定 commit 与许可证快照 |
| `upstream/licenses/` | `upstream/hermes-agent/LICENSE`、`upstream/hermes-official-plugins/LICENSE` | 2026-12-25 | 许可证原文（仅文本） |
| `client-behavior/` | `client-behavior/` | 2026-12-25 | 官方开源客户端行为规范：连接/事件/交互/本地化/状态机/差异/建议（9 个 md） |
| `mobile-ux/` | `mobile-ux/` | 2026-12-25 | M1/M2 公开移动端功能矩阵、交互规范、术语、真机清单、待验证问题、跟踪方案（`01`–`06`、README、sources） |
| `protocol-recordings/` | `protocol-recordings/` | 2026-12-25 | 隔离 Hermes 1.1.0 `/api/ws` 实测：README、`summary.json`、`frames.jsonl`（434 条脱敏帧）、`probe_ws.py` |
| `tracking/` | `tracking/` | 2026-12-25 | 官方上游每 3 天巡检：`check_upstream.py`、README、`BASELINE.md`、`state.json`、`runs.jsonl`、最新基线快照 |
| `tracking/mobile-ux/` | `mobile-ux/tracking/` | 2026-12-24/25 | 移动端专项跟踪：`check_upstream.sh`、`CHANGELOG.md`、3 个文本基线摘要（App Store/变更摘要） |
| `ui-design/` | `ui-design/` | 2026-12-25 | M4 前置 SwiftUI 界面规格、验收用例、文案键（md + `copy-keys.json`，完整交付） |

说明：

- `protocol-recordings/frames.jsonl` 保留 434 条脱敏录制；文件 408,702 字节（< 2 MB）。录制来源为隔离实例 `127.0.0.1:19419`（Hermes 1.1.0 / `064c0c9`），不是生产抓包。
- `tracking/check_upstream.py` 以脚本所在目录为根（`ROOT = Path(__file__).resolve().parent`），可在此副本目录运行；可选 GitHub token 只在进程内用于 API 请求（路径 `/opt/data/.github_token` 或 `GH_TOKEN`/`GITHUB_TOKEN`），不写入产物。`tracking/mobile-ux/check_upstream.sh` 同样使用脚本目录。
- `protocol-recordings/probe_ws.py` 中的隔离实例路径为 `/opt/data/hermes-test-instance`（测试用）；脚本读取 600 凭据文件仅用于请求，不打印/不落盘；禁止指向生产实例。
- `ui-design/` 已完整交付（README/01–06/sources/copy-keys md+json），本次全部入仓；无半成品。

## 3. 未入仓资产与原因

| 外部路径 | 大小 | 未入仓原因 |
|---|---:|---|
| `upstream/hermes-agent/` | 247 MB | 上游源码克隆（含 `.git`/依赖/大文件）；仅保留审计文档、固定 commit 与 LICENSE，不复制源码树 |
| `upstream/hermes-official-plugins/` | 37 MB | 上游插件源码克隆；仅保留审计文档与仓库 LICENSE |
| `meta/` | 12 MB | 原始 GitHub 组织/仓库元数据、trees JSON、raw 文件；非文档/脚本/录制，属大体积原始快照 |
| `mobile-ux/raw/` | 18 MB | App Store/官方博客/首页 HTML、Issue/Release 原始 JSON、截图等品牌与原始抓取资产 |
| `mobile-ux/tracking/snapshots/` 下的大 JSON/HTML/文档快照 | 约 2.2 MB（整棵 tracking 2.3 MB，仅保留 3 个文本摘要约 34 KB） | 避免复制巨大的原始 JSON/HTML 快照；保留脚本、CHANGELOG 与轻量摘要基线 |
| `tracking/cache/` | 76 KB | 巡检用的公开文档全文缓存（用于 diff），非基线必需；保留基线快照与状态文件 |
| 其他单文件 > 2 MB 的无关原始数据 | — | 按体积规则排除；本次入仓最大文件为 `protocol-recordings/frames.jsonl`（408,702 字节） |

未复制任何 App Store 截图、官方图标/logo、品牌字体或官方文案资产；`ui-design/` 仅含自写规格与文案键清单。

## 4. 敏感与体积检查

检查时间：2026-12-25；对象：`research/hermes-ios/` 全部 51 个文件 + `docs/hermes-integration/RESEARCH-INDEX.md`（共 52 个；其中 47 个为本次新增研究文件，含既有 3 个 M5/M3 文档与重写的本 README）。

检查模式（只报告文件/行/类型，不输出命中值）：

- token/密钥：GitHub token（`gh*_`/`github_pat_`）、OpenAI 风格 `sk-*`、AWS `AKIA*`、Slack `xox*`、Google API key、JWT、私钥头（`BEGIN ... PRIVATE KEY`）；
- 认证头：`Authorization`/`Bearer`/`Cookie`/`Set-Cookie`/`X-Hermes-Session-Token`/`X-Hermes-Mobile-Device-Token`/`xi-api-key` 后跟真实值；
- 凭据赋值：`password`/`secret`/`api_key`/`install_key`/`preview_key`/`access_token`/`refresh_token`/`client_secret` 后跟长值；
- 查询参数：`?token=`/`?ticket=` 后跟非占位值；
- 个人数据：邮箱正则、中国大陆手机号正则。

扫描结论：

- **无** token/密码/Authorization/Cookie/私钥/JWT/API key/手机号命中；无真实凭据值。
- **仅发现 2 处邮箱**：`mobile-ux` 跟踪基线摘要的两行公开支持邮箱（来自官方公开文档的退款/隐私联系方式）。已从入仓副本中脱敏为 `<EMAIL_REDACTED>`（原值不打印、不写入本仓库），行类型为官方支持联系方式，不是个人用户数据。
- `protocol-recordings/`：独立核对 `frames.jsonl`/`summary.json` 的敏感键取值，只有 `[REDACTED]`、数值型 token 统计字段（`*_tokens`）与本地 `ws_token_file` 路径；无测试凭据值、无 `Authorization`/`Bearer`/`Cookie` 原文（与录制 README 的脱敏说明一致）。
- `probe_ws.py` 与 `tracking/check_upstream.py` 只包含凭据文件路径与读取逻辑，不含任何密钥值。
- 体积：`research/hermes-ios/` 总计 1,936,843 字节（约 1.85 MiB，51 个文件，含 `AUDIT-REPORT.md`/`MODULE-MAP.md`/`TEST-PLAN.md` 与重写的本 README）；本次新增 47 个研究资产文件 + `docs/hermes-integration/RESEARCH-INDEX.md`（1 个）；单文件最大 408,702 字节（`frames.jsonl`），无新增文件 > 2 MB。

## 5. 使用与更新

- 每 3 天上游巡检：在 `research/hermes-ios/tracking/` 运行 `python3 check_upstream.py`（无变化仅一行；实质变化才生成影响/候选任务，不自动升级生产）；移动端公开资料跟踪用 `tracking/mobile-ux/check_upstream.sh`。
- 协议/行为结论以固定 pin 为准；上游更新后先读 `tracking/BASELINE.md`/`state.json` 与上游 release，再决定是否生成兼容影响报告；不得把历史版本当当前版本。
- 录制复现只在隔离实例进行；本仓库不保存 token、密码、Cookie、真实用户数据或生产抓包原文。
- 新增研究材料时保持本索引同步更新，并继续执行脱敏/体积检查。
