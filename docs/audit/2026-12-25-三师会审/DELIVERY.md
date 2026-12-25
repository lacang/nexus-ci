# 0.8.1 交付说明（DELIVERY）

- 分支：`feat/nexus-hermes-dsh-merge`；基线 `feat/hermes-official-ios-integration` @ `36a484f`。
- 当前版本：**0.8.1 (15)**（0.8.0(13) → 0.8.1(14) 三师修复 → 0.8.1(15) 复验回归修复）。
- 最低系统：**iOS 17.0**；`NexusHermesWidgets` 扩展 iOS 16.2+。
- 状态：**候选/待发布**；未修改 `releases/*` 生产稳定源；不推 master、不 force。

## 1. 构建证据

### 0.8.1(14)（已完成）
- CI：`lacang/nexus-ci` run `51724019299`（attempt 2 success；attempt 1 runner 容量取消）；mirror source `d9a5469`。
- 运行 URL：https://github.com/lacang/nexus-ci/actions/runs/51724019299
- IPA 路径：`/opt/data/nexus-release-candidates/0.8.1-hermes-dsh/Nexus-0.8.1-unsigned.ipa`
- IPA 大小：`8,801,789` bytes；SHA-256：`f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`
- 校验：plist `0.8.1 (14)`、`MinimumOSVersion=17.0`、Widget appex 存在；`NexusSelfTest 192/192`；Swift tests `179/7 skipped/0 failures`。
- 说明：该产物为 0.8.1(14)，**不含** 0.8.1(15) 的 V-NEW-01/02/03 修复；仅作构建成功基线证据。

### 0.8.1(15)（待构建 worker 回填）
- 源码提交：本轮回归修复提交（见分支最新 HEAD；构建后由发布 worker 记录 commit）。
- IPA 路径：`<待 nexus-ci 0.8.1(15) 构建产物路径>`
- IPA 大小：`<待填>`；SHA-256：`<待填>`
- NexusSelfTest：`<待填>`（预期 193/193，含 appBuild 断言）；Swift tests 179/7 skipped。
- 预发布链接：`<待发布 worker 填；releases/* 不本流程修改>`

## 2. 文档索引

- 三师原报告/统一表：`docs/audit/2026-12-25-三师会审/{jobs,musk,altman,MASTER-ISSUE-TABLE}.md`
- 三师复验：`verify-jobs.md`、`verify-musk.md`、`verify-altman.md`、`VERIFICATION.md`
- 修复逐项：`FIX-REPORT.md`（含 0.8.1(15) V-NEW 回归修复）
- 发布说明：`docs/RELEASE-NOTES-0.8.1.md`
- 合并报告：`docs/merge/NEXUS-MERGE-REPORT.md`、`docs/merge/MAC-BUILD.md`

## 3. 本轮交付边界

- 已做：V-NEW-01（10 key + 检查器模块 key 完整性/25 tests）、V-NEW-02/A13（DevicesView DSH 分区+错误 banner+重试）、V-NEW-03（DSH 步骤真实换行）、V-NEW-05（文档/归档/交付说明）、M-16/17/18/20 低风险、build 15、本地验证。
- 未做：真机/截图；N-27 统一 OAuth、N-29 原服务端原子编辑重发、N-09 DSH 移动适配、其余 P2（M-12/13/14/15/19/21/22、J-06/09/10/13 等）原因见 FIX-REPORT。
- 回滚：不修改 `releases/*`；如发布异常，仅回退候选版本标签/停止发布，源码分支保留历史；不 force push。
