# 上游跟踪变更记录

## 2026-12-25（基线）
- 来源：官方文档、App Store US/CN/HK/TW/SG、GitHub Releases、GitHub Issues（Mobile 标题）。
- 快照：`tracking/snapshots/20261224/`（UTC 2026-12-24T19:16Z 抓取）。
- 结果：
  - App Store US 版本 1.0，2026-12-16 发布，最低 iOS 26.0，语言仅 EN，6 张截图，4.70/201 评分；CN 区 `count=0`。
  - Mobile 文档：iOS 26.0+；iOS 版不含中国大陆；Device Access FAQ 称“not currently enabled”；通知类别/E2E/锁屏无操作；推送需 `hermes-mobile-app-connector`。
  - Tools/Tools Reference：connector 0.23.6+ 默认安装；16 个 `mobile_device` 工具；Reminders iOS only；按 agent 授权。与 FAQ 冲突，已记入 `05-open-questions.md` Q0-4。
  - Releases：v1.1.0（2026-12-23）含 Hermes Cloud 复制、通知托盘 Hermes Mobile QR、HEIC 粘贴；v1.0.6（2026-12-16）修 Cloud push；v1.0.0（2026-12-08）connector 默认安装。
  - Issues：标题含 Mobile 共 387 条（187 bug / 107 feature / 93 其他，粗略统计）；高相关见 `05`。
- 影响：建立 M1/M2 基线；无需动作；下次按 3 天节奏跟踪。
- 证据：`tracking/snapshots/20261224/`；`raw/`。

## 模板（下次复制）
```text
## YYYY-MM-DD（第 N 次）
- 来源：
- 变化：
- 影响：M1 功能矩阵 / M2 交互规范 / 汉化 / 真机清单 / 无
- 动作：
- 证据：
```
