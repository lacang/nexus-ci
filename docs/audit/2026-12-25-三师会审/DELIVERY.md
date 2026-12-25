# 0.8.1 交付说明（DELIVERY）

- 分支：`feat/nexus-hermes-dsh-merge`；基线 `feat/hermes-official-ios-integration` @ `36a484f`。
- 当前版本：**0.8.1 (15)**（0.8.0(13) → 0.8.1(14) 三师修复 → 0.8.1(15) 复验回归修复）。
- 最低系统：**iOS 17.0**；`NexusHermesWidgets` 扩展 iOS 16.2+。
- 状态：**候选已发布 GitHub Pre-release（`hermeskit-0.8.1-rc2`），非稳定版、未经真机验收**；未修改 `releases/*` 生产稳定源；不推 master、不 force。`master` 仍 `12fa483`。
- 代码提交：**`9e155bc71b68fdbd34d7de7032a6e513ccd5ff67`**（0.8.1(15)）；本交付文档更新为 docs-only commit，仅文档差异、不重编 IPA。

## 1. 构建证据

### 0.8.1(15)（最终构建，已发布 rc2）
- CI：`lacang/nexus-ci` **run `51729808772`**（run #8，attempt 1，**success**；created 2026-12-25T05:10:41Z，updated 05:27:26Z；Xcode 16.4 / iOS 18.5 SDK；XcodeGen 2.49.1；`BUILD_SECONDS=366`；guard/build/validate/upload 全成功）。
- 运行 URL：https://github.com/lacang/nexus-ci/actions/runs/51729808772
- 镜像：nexus-ci 分支 `mirror/0.8.1-9e155bc` @ **`9f260fba177d2b5c30c8c334998c6d300cea1ae6`**（merge nexus-ci main `7baf1ca` 完整日志 workflow + 源 `9e155bc`；相对源码树仅 `.github/workflows/ios-unsigned-ipa.yml` 1 行 `build | tee build.log` 差异，无应用源码差异）。
- Artifact：`nexus-0.8.1-unsigned-ipa`（id `17827124738`，zip `8,729,549` bytes，SHA-256 `caf5ed3607acc5eaf12dc49510d94c7e6bf729fe01cc9866d636f65f16da4de6`）。
- IPA：`/opt/data/nexus-release-candidates/0.8.1-hermes-dsh-build15/Nexus-0.8.1-unsigned.ipa`，**8,823,447 bytes**，SHA-256 **`97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`**（与包内 `Nexus-0.8.1.sha256` / `SHA256SUMS` / Release asset digest 一致；unzip 校验通过）。
- Info.plist：`CFBundleIdentifier=com.tianshu.nexus`、`CFBundleShortVersionString=0.8.1`、`CFBundleVersion=15`、`MinimumOSVersion=17.0`、`CFBundleDevelopmentRegion=zh-Hans`、`NSSupportsLiveActivities=true`；URL schemes `nexus` + `nexus-hermes`；方向 Portrait + LandscapeLeft + LandscapeRight；权限文案 Face ID/相机（含 DSH 扫码/拍摄）/相册/相册新增/麦克风/本地网络齐全；arm64。
- Widget：`PlugIns/NexusHermesWidgets.appex/` 存在且含二进制；`com.tianshu.nexus.hermeswidgets`、版本 `0.8.1(15)`、`MinimumOSVersion=16.2`、`com.apple.widgetkit-extension`。
- 本地化资源（IPA 实测）：`NexusCore_NexusCore.bundle/zh-Hans.lproj/Localizable.strings` **848 keys**；`NexusHermesKit_NexusHermesKitUI.bundle/...` **908 keys**（Widget appex 内副本 908；唯一 key 合计 **1756**）；**新增 10 个 Hermes UI key 全部在 IPA 的 UI catalog 中命中**（`servers.tokenHelpSteps`、`servers.connectAction`、`servers.forget.confirm`、`servers.forget.confirmMessage`、`servers.disconnect.confirm`、`notifications.clearAll.confirm`、`notifications.clearAll.confirmMessage`、`chat.retry.continuePrompt`、`chat.editResend.restoredOriginal`、`chat.editResend.originalLost`）；DSH 配对步骤 key 为真实换行。
- toolchain.txt：`NexusSelfTest: 193/193 checks passed, failures=0`、`NEXUS_SELFTEST_EXIT=0`；`SWIFT_TEST_TOTAL=Executed 179 tests, with 7 tests skipped and 0 failures (0 unexpected) in 4.569 (4.586) seconds`、`NEXUSHERMESKIT_TEST_EXIT=0`；24 个 Test Suite 结论 passed。
- 本机静态/逻辑验证：本地化 1756/1756、hardcoded 0；`tools/tests` 35 tests；secrets errors 0/warnings 0；fixtures 44；`NexusHermesKit` 179/7 skipped；DSH harness 35/35；`swiftc -parse` 通过。
- 完整构建日志：`/opt/data/merge-recon/nexus-ci-run-51729808772.log`。

### GitHub Pre-release（rc2，已发布）
- URL：**https://github.com/lacang/nexus/releases/tag/hermeskit-0.8.1-rc2**（release id `496974867`；tag `hermeskit-0.8.1-rc2` → commit `9e155bc`；`prerelease=true`、`draft=false`、`releases/latest` 未标此 release）。
- 标题：`Nexus 0.8.1 build 15 HermesKit+DSH（三师会审复验修复候选版·未经真机验收）`。
- Assets：`Nexus-0.8.1-unsigned.ipa`（id `938758568`，8,823,447 bytes，digest `sha256:97c6cd1c…`）、`SHA256SUMS`（id `938758824`，91 bytes，`sha256:530bc096…`）、`CHANGELOG-zh.md`（id `938758869`，11,858 bytes，`sha256:ecb0a5ac…`）、`RELEASE-NOTES-0.8.1.md`（id `938758905`，12,740 bytes，`sha256:d0f32434…`）；已通过 API 重新下载 IPA 校验大小/SHA 与本地一致。
- 旧 Pre-release `hermeskit-0.8.1-rc`（release id `496946358`，build 14）：资产保留（IPA 8,801,789 bytes / `f8584fb9…`）；正文顶部已加粗警告 **「已被 hermeskit-0.8.1-rc2 取代，存在 P1 回归，请勿安装」**；仍 `prerelease=true`、未标 latest。旧候选目录 `/opt/data/nexus-release-candidates/0.8.1-hermes-dsh/` 保留并新增 `SUPERSEDED.md`（不删旧 IPA）。

### 0.8.1(14)（历史/已废弃）
- CI：nexus-ci run `51724019299`（attempt 2 success；attempt 1 runner 容量取消）；mirror source `d9a5469`；IPA `8,801,789` bytes / `f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`；NexusSelfTest 192/192；Swift tests 179/7 skipped。
- 说明：build 14 存在 P1 回归（Hermes UI 缺失 10 个 L10n key / V-NEW-01；设备页无 DSH 分区与错误重试 / V-NEW-02/A13），**已被 rc2 取代，请勿安装**；仅保留作构建成功与历史证据。

## 2. 文档索引

- 三师原报告/统一表：`docs/audit/2026-12-25-三师会审/{jobs,musk,altman,MASTER-ISSUE-TABLE}.md`
- 三师复验：`verify-jobs.md`、`verify-musk.md`、`verify-altman.md`、`verify-altman-v2.md`、`VERIFICATION.md`
- 修复逐项：`FIX-REPORT.md`（含 0.8.1(15) V-NEW 回归修复与 build15 编译修复说明）
- 发布说明：`docs/RELEASE-NOTES-0.8.1.md`（已更新 build15 构建状态）
- 合并报告：`docs/merge/NEXUS-MERGE-REPORT.md`、`docs/merge/MAC-BUILD.md`

## 3. 本轮交付边界

- 已做：V-NEW-01（补齐 Hermes 10 key + 检查器模块 key 完整性/三元字面量/35 tests）、V-NEW-02/A13（DevicesView DSH 分区+错误 banner+重试）、V-NEW-03（DSH 配对步骤真实换行）、V-NEW-05（文档/归档/交付说明）、M-16/17/18/20 低风险；build15 编译修复（`DevicesView` Section 显式 header/footer）；nexus-ci 真实构建与 IPA 全量校验；rc2 Pre-release 与旧 rc 警告；候选目录/文档更新。
- 未做：真机/截图（M5）；N-27 统一 OAuth、N-29 原服务端原子编辑重发、N-09 DSH 移动适配、其余 P2（M-12/13/14/15/19/21/22、J-06/09/10/13 等）原因见 FIX-REPORT；`verify-altman-v2.md` 指出的 G1 首次启动/DSH 配对路径偏长（约 5 步/6+ 步）为体验遗留，未在 build15 路线中改变。
- 回滚：不修改 `releases/*`；稳定 0.6.1（`226c4a94…`）、0.7.0 rc4（`fe89156f…`）保留；build14 废弃不用于回滚；源码分支保留历史、不 force push；生产/3095/nginx 未触碰。
