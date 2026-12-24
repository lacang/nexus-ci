# 研究资产索引（M1/M2/M4 前置）

完整索引见 [`research/hermes-ios/README.md`](../../research/hermes-ios/README.md)。

- 归档日期：2026-12-25；分支：`feat/hermeskit-research`。
- 固定上游：hermes-agent main `50deabc2083cf16e103438ed4bfc3db58cfff0fc`（Release v1.1.0 `064c0c9df2d1df27a813b5978bcd11fd757dcb2d`）；hermes-official-plugins `4ee5f2e99f354acd93753763439c268fa40af808`（connector 2.0.4）。
- 已入仓：`research/hermes-ios/{upstream,client-behavior,mobile-ux,protocol-recordings,tracking,ui-design}` 与既有 `AUDIT-REPORT.md`/`MODULE-MAP.md`/`TEST-PLAN.md`。
- 排除：上游源码克隆（284 MB）、`meta/`（12 MB）、`mobile-ux/raw/`（18 MB）、大体积 JSON/HTML 快照、`tracking/cache/`；均只保留文档/脚本/脱敏录制/轻量基线。
- 敏感扫描：新增文件无 token/密钥/Authorization/Cookie/私钥/手机号；`mobile-ux` 跟踪基线中的 2 处公开支持邮箱已在入仓副本脱敏为 `<EMAIL_REDACTED>`。
- 许可证：hermes-agent 为 MIT + 凭据/分叉附加声明；official-plugins 为 MIT；许可证原文见 `research/hermes-ios/upstream/licenses/`。
