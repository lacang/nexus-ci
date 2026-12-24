# M1 固定提交与许可证快照（2026-12-25，Asia/Shanghai）

只读克隆；`hermes-agent` 为 blobless + sparse checkout（gateway/web/hermes_cli/tui_gateway/plugin-catalog/apps/docs 等），其余为浅克隆或 raw 文件核验。

| 仓库/资产 | 固定 SHA / 版本 | 日期 | 许可证（证据） | 用途 |
|---|---|---|---|---|
| `NousResearch/hermes-agent` main | `50deabc2083cf16e103438ed4bfc3db58cfff0fc` | 2026-12-24 | MIT + 凭据/分叉附加声明（`LICENSE:1-32`） | 服务端/网关/Webapp/Desktop/协议契约 |
| `NousResearch/hermes-agent` Release `v1.1.0` | `064c0c9df2d1df27a813b5978bcd11fd757dcb2d` | 2026-12-23 | 同上 | 生产基线版本（本机 `hermes --version` 亦为 v1.1.0 / 064c0c9d） |
| `NousResearch/hermes-official-plugins` main | `4ee5f2e99f354acd93753763439c268fa40af808` | 2026-12-24 | MIT（`LICENSE:1-21`） | 官方插件；含 `hermes-mobile-app-connector` 2.0.4 |
| 其中 `hermes-mobile-app-connector` | 目录 `hermes-mobile-app-connector`；`plugin.yaml:4` version 2.0.4 | 2026-12-24 | 仓库根 MIT + `pyproject.toml:6` `license = { text = "MIT" }`；无独立 LICENSE 文件 | 官方移动端 connector（推送/设备能力） |
| 插件目录固定点（hermes-agent `plugin-catalog/hermes-mobile-app-connector.yaml:3`） | `104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060` | 2026-12-23 前后 | 同上 | 目录 pin；与上表 4ee5f2e 相比该子目录无文件变更（compare 仅显示其余 21 个提交/29 文件） |
| `NousResearch/hermes-labs-plugins` | `39fa2bdb4bbd77d7ed6d2feac9532fbe5ee95761` | 2026-12-24 | MIT（`LICENSE:1-21`） | 实验插件 |
| `NousResearch/hermes-example-plugins` | `fb6726740efccccd56ddb117c25f1d1f3d4edd65` | 2026-10-05 | MIT（`LICENSE:1-21`） | 插件示例 |
| `NousResearch/hermes-agent-self-evolution` | `aa79534d6dbd5da538096be53edbf29ce5bdfd25` | 2026-12-24 | MIT（`LICENSE:1-21`） | 研究工具 |
| `NousResearch/Hermes-Bot-Mode` | `80fee22582b871b9765a65e2992b8b5a8211c9f8` | 2026-08-17 | MIT（`LICENSE:1-21`） | Desktop Bot Mode |
| `NousResearch/hermes-e2e-evidence` | `65d9ce29294458f59265288ad5e4faf84a9c46d6` | 2026-07-23 | 无 LICENSE 文件（raw 404；仓库仅 README） | CI 证据，不可复用 |
| NousResearch 组织公开仓库清单 | 124 个公开仓库（`meta/nousrepos.json`） | 2026-12-25 抓取 | 逐仓库 license 字段见清单 | iOS 客户端源码存在性证据 |

## 说明

- `hermes-agent` 的 GitHub API `license.spdx_id` 为 `NOASSERTION`，原因是 LICENSE 在 MIT 正文后附加了“第三方凭据与分叉声明”；MIT 正文本身在 `LICENSE:1-21`。
- `hermes-official-plugins` 无 Release/Tag；按 main 提交跟踪。`hermes-agent` 有 `v*` 稳定 Release 与 `canary.*` 预发布 Release。
- App Store 元数据（另一执行单元的公开抓取）：`Hermes Agent by Nous Research`，bundle `ai.nousresearch.hermes.mobile`，版本 `1.0`，2026-12-16 上线，最低 iOS 26.0；**无对应的公开源码仓库**。
