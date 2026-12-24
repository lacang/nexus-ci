# 上游巡检基线报告（Nexus-HermesKit）

- 基线时间：2026-12-24T19:26:36Z
- 脚本：`tracking/check_upstream.py`（v1）
- 本次请求：17 / 20（API 11 / raw 6，重试 0）
- 耗时：22896 ms；GitHub token：已加载（不打印）

## 关键值

- hermes-agent main HEAD：`51458a05ba5b718a8704bea98757e154d6624827`（2026-12-24T19:02:54Z，test: restore signal handlers after the Kanban daemon test）
- 稳定 Release：`v1.1.0`（2026-12-23T20:36:48Z）
- canary Release：`canary.20261224T064601Z-v1.1.0`（2026-12-24T07:22:15Z）
- hermes-official-plugins main HEAD：`4ee5f2e99f354acd93753763439c268fa40af808`
- connector：版本 `2.0.4`，requires_hermes `>=0.23.6`，openapi `2`
- catalog pin：sha `104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060`，version `2.0.4`，default `True`，requires_hermes `>=0.23.6`
- App Store US：`Hermes Agent by Nous Research`，version `1.0`，released `2026-12-16T14:17:41Z`，minOS `26.0`，languages `['EN']`，bundle `ai.nousresearch.hermes.mobile`
- 官方文档：mobile `2bc0065f95d02cec`（220 行）；webapp_auth `e484f8e55a15b1f8`（626 行）
- 组织仓库：本页 100 个；iOS/Swift 候选 0 个
- 安全公告：4 条

## 关键协议文件 commit

| 文件 | commit | 日期 | 说明 |
|---|---|---|---|
| `gateway/session_contract.py` | `f05b342d1551` | 2026-12-18T20:42:20Z | fix(gateway): expose detached holds and recheck them without replay |
| `gateway/session_controls.py` | `b51633447838` | 2026-12-23T18:21:27Z | fix(gateway): send Desktop's resume the history page's display fields |
| `tui_gateway/contracts/canonical_sessions.py` | `23cac18d0b60` | 2026-12-23T19:17:57Z | fix(desktop): show a message sent mid-turn once |
| `tui_gateway/contracts/events.py` | `bd68ffc1989b` | 2026-12-24T15:25:27Z | feat: explain the last prompt-cache miss locally |
| `hermes_cli/web_server_chat.py` | `6c749cb6b5b6` | 2026-12-21T17:04:53Z | fix(webapp): end one native login across renewals and close its sockets |
| `hermes_cli/dashboard_auth/routes.py` | `f6e8f6bb8243` | 2026-12-21T17:04:54Z | fix(webapp): bind native revocation to the named login in one store |

## 安全公告

| GHSA | 级别 | 发布 | 范围 | 摘要 |
|---|---|---|---|---|
| GHSA-8hwc-9vw4-p6q9 | high | 2026-12-02T18:30:16Z | >= 0.20.1, < 0.21.1 | Messaging gateway: any allowed chat user could run host shell commands through /goal gate add |
| GHSA-jhq9-2fj9-wjvq | high | 2026-12-16T19:22:09Z | <= 1.0.0 | Dashboard git review routes pass the `base`/`ref` query value to git as an option, allowing arbitrary file overwrite/truncation via `--output=` (cross-site GET in gated mode) |
| GHSA-p22p-9ph6-gmrh | high | 2026-11-19T15:18:44Z | >= 0.21.6, < 0.23.2 | Bot Desktop screen env file from the terminal backend sets arbitrary environment variables for agent-machine processes |
| GHSA-rfch-f32v-386j | medium | 2026-12-07T02:22:48Z | <= 0.23.3 | Plugin enable-gate bypass: a plugin installed with `--no-enable` executes by self-declaring an enabled plugin's name (incomplete fix of GHSA-mcfc-hp25-cjv7) |

## 基线状态文件

- `tracking/state.json`：最近一次确认的稳定状态（仅实质变化时更新）。
- `tracking/snapshots/`：基线/变化快照（JSON）。
- `tracking/cache/`：文档最近内容缓存（用于生成行级 diff；公开文档）。
- `tracking/runs.jsonl`：每次运行日志（无 token、无正文）。
- 下次运行若全部相同，只输出一行 `NO_CHANGE`；有变化时输出影响与候选任务。

## 验证记录

- 2026-12-24T19:27:04Z 立即重跑：输出 `NO_CHANGE ... requests=17/20 ... ms=19997`，仅 1 行；`state.json` mtime/size 未变化，`runs.jsonl` 追加一条 `no_change`。
- 2026-12-24T19:27:29Z `--json` 重跑：`status=no_change`、`changes=0`、`requests.total=17`。
- 变化路径在 `/tmp` 临时副本验证（不污染正式状态）：模拟协议文件 commit、connector 版本、文档内容、安全公告、新 iOS 仓库均被识别；`priority=high`，生成 impact/candidate_tasks/snapshot/diff。
- 基线 HEAD 为 `51458a05`（2026-12-24T19:02:54Z），较 M1 审计快照 `50deabc` 更新；稳定 Release/connector/App Store 与 M1 结论一致。
- 请求上限：基础 17 次（11 API + 6 raw），HEAD 变化时最多 +1 次 compare，剩余预算留给重试；硬上限 20。
- 组织仓库取创建时间倒序首页 100（2026-12-25 M1 快照显示组织公开仓库 124 个；新仓库必然出现在首页）。未发现 iOS/Swift 候选仓库；安全公告 4 条（均为既有，见上表）。
- Token：检测到 `/opt/data/.github_token` 并仅在进程内存中使用；已扫描 `tracking/` 产物，无 token 值、无 Authorization 头写入。
