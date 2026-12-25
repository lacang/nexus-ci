# 第二轮审计 · Fix-C 修复报告（R2-F-14/15/16/25/34/35/36/37）

- 日期：2026-12-25
- 分支：`fix/round2-c-visual`（worktree `/opt/data/worktrees/nexus-round2-fix-c`，基线 `6814539`）；只本地 commit，未 push。
- 角色：Fix-C 开发；后续由独立复核。`deviceVerified` 保持 `false`（无真机/模拟器）。
- 输入：`docs/audit/round2/FINAL-ISSUE-TABLE.md`、`DARIO-REVIEW.md`、`jobs.md`、`musk.md`、`altman.md`（原样归档于同目录）。

## 1. 按 R2-F 编号

| 编号 | 状态 | 修改（文件:行） | 验收/证据 |
|---|---|---|---|
| R2-F-14 半透明与对比 | 已修（静态） | `NexusDesignTokens.swift:14-46`（token + stateTint 白名单）；`DesignSystem.swift:28-70,191-193`；`HermesTheme.swift:15-38,87-94,149-151,235-238`；`HermesMarkdownText.swift:153,165,178,185,201`；`HermesAttachmentViews.swift:28,115`；`HermesMessageViews.swift:57-59,123,249,286-288,333,433-435,453`；`HermesInteractionViews.swift:130-132,298-300,329-331,468`；`HermesComposerView.swift:90,377-379`；`HermesSessionsView.swift:258-261`；`HermesConnectionBanner.swift:56-59`；`CodexView.swift:120,188`；`ChatView.swift:239-240`；`DSHConsoleView.swift:330-338`（scrim 全实色） | `CONTRAST.md`：正文最低 4.55:1（groupedFill）/tint 最低 4.66:1；非文本语义色 ≥3.20:1；非材质 `<0.14` 底色/图例/卡片 0 残留；描边统一不透明 separator 或实色状态色 |
| R2-F-15 视觉验收/设计系统 | 已修（静态）+ 真机待办 | 新增 SwiftPM target `NexusDesignTokens`（`Package.swift:14,18-20,32`；`NexusCore/Package.swift:20`）；`DesignSystem.swift:3,28-53`、`HermesTheme.swift:4,12-38` 仅别名；`HermesComposerView.swift:18-24,84,118-154,186`；`HermesMessageViews.swift:19-20,37,143-148`；`DSHConsoleView.swift:115-213,223,275`；`textSecondary/textTertiary` 调对比 | token 值定义仅 1 处（`NexusTokens`）；`SCREENSHOT-MATRIX.md`（浅/深×竖/横×键盘×滚动×App Switcher×大字号）；`deviceVerified=false` |
| R2-F-16 DSH 字体间距 | 已修（静态） | `DSHConsoleView.swift:337,452,520,533,701,809,813`（`NexusFont.caption2` 12pt）；间距统一 `NexusSpace` 8/12/16/24（20/10/7/3 等清零）；删除 `DSHLegacyStyle.swift`（Palette/NexusBackground/nexusCard shim 全删）；`DSHQRScanner.swift:74` | DSH 目录 grep 原始 `.caption2` = 0；grep `Palette/NexusBackground/nexusCard` 0；真机浅/深色复核项列入截图矩阵 S-07..S-10 |
| R2-F-25 DSH 顶栏/错误态 | 已修（静态） | `DSHConsoleView.swift:46-49,115-213`（`DSHConsoleBar` 合并两条顶栏；关闭按钮 `.font(.body)` 见 129-132；按钮 `@ScaledMetric` 122-123）；`DSHConsoleView.swift:608`（ScrollViewReader）、`701,715`（ErrorBanner）、`741-753`（onChange 滚动+聚焦；字段 `.focused` 见 614,660,679,685）；`228-233` 空态复用 `EmptyStateView` | 顶栏实现 1 处；保存失败 ErrorBanner + 滚动到 `dsh-save-error` + 聚焦 link/origin/code；空态复用共享组件 |
| R2-F-34 首次引导 | 已修（静态）+ 真机走查 | `AppGuideView.swift:69-85,118-152`（快捷动作+延迟 0.35s）；`RootView.swift:36-52`（连接 Hermes / 配对 DSH 路由）；`DSHInstanceStore.swift:177`（`addPresented`）；`DSHHubView.swift:58,95-100`（绑定 addPresented）；`Localizable.xcstrings` 新增 3 key | `GUIDE-WALKTHROUGH.md`：Hermes ≤3 步、DSH 配对 2–3 页，跳过/取消/失败路径保留；真机项列出 |
| R2-F-35 文档统计 | 已修 | `docs/RELEASE-NOTES-0.8.1.md:6-7,49,60,68-72,85+`；`docs/audit/2026-12-25-三师会审/FIX-REPORT.md:3,6,69,71,104,113` + 第九节；`docs/merge/NEXUS-MERGE-REPORT.md:14,20,50,55,85,110,117-118,126-129`；`docs/19-全双工语音实现.md:3,5,136-154,162`；归档 `docs/audit/round2/` | FIX-REPORT 头部与 §二 表格一致（P1 22/2/0；P2 12/8/4，脚本核验）；四份文档 grep 无 `0.8.1(14)/0.8.1 (14)/未编译/23 modules/尚未挂载/待构建`（历史构建以“历史构建 14”表述）；build 15 = run 51729808772 success；docs/19 与 server.py 已挂载+后端未注入一致 |
| R2-F-36 检查器 | 已修 | `tools/check_localization.py:491-498`（catalog 字面反斜杠转义报错）、`647-649`（localized 仅 decoded runtime key）；`tools/tests/test_check_localization.py:473-517`（3 条回归）；`docs/hermes-integration/zh-Hans-glossary.json` 技术词白名单 23 token | `tools/tests` 38 OK（checker 28）；真实仓库 1759/1759、missing 0、hardcoded 0、warnings 0；反例测试在旧实现下会假绿/不报错 |
| R2-F-37 证据链 | 已修（文档/CI） | `.github/workflows/ios-unsigned-ipa.yml:135,137-144`（完整 build.log 入主 artifact + always 上传）；`docs/audit/round2/TEST-EVIDENCE.md`；`SCREENSHOT-MATRIX.md` | 4 条真机用例（D-01..D-04）+ D-05 引导走查、fake 流测试说明、CI 日志差异说明；`deviceVerified=false` 未伪置 true |

## 2. 本机自测结果（2026-12-25，Linux Swift 6.1.2）

- `source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`：**179 tests, 7 skipped, 0 failures**。
- `python3 -m unittest discover -s tools/tests -p 'test_*.py'`：**38 tests OK**（含新增 3 条 R2-F-36 回归）。
- `python3 tools/check_localization.py`：**exit 0**；1759/1759（UI 908 + Core 851）；missing 0；hardcoded 0；warnings 0。
- `python3 tools/check_secrets.py --root . --json`：**errors 0 / warnings 0**。
- `bash tests/hermes-compatibility/run_selftest.sh`：**44 tests, ALL SELFTESTS PASSED**。
- `swiftc -parse`：所有改动 Swift 通过（唯一失败为已删除的 `DSHLegacyStyle.swift`）。
- `swift package dump-package`：NexusCore / NexusHermesKit 均 exit 0。
- 未运行：`NexusSelfTest`（需 macOS/Xcode）、nexus-ci 新构建、真机/模拟器。

## 3. 遗留/风险

1. **真机全部待验**：`deviceVerified=false`；D-01..D-05 与截图矩阵需真机；视觉对比为静态计算。
2. **新构建未跑**：新增 `NexusDesignTokens` target 与 `NexusCore` 包依赖、删除 `DSHLegacyStyle.swift`、SwiftUI 新代码需 nexus-ci 重建验证；历史 run 51729808772 对应旧 commit `9e155bc`，不代表本分支。
3. **workflow 镜像差异**：主仓 workflow 已保留完整 `ios/build.log`；nexus-ci 镜像需同步（记录于 `TEST-EVIDENCE.md` §3），历史 `51729808772` 完整日志缺口仍需回补。
4. **F-13 由 Fix-A 负责**：`HermesComposerView.swift` 材质层序/tint/顶线（0.30、0.6 描边）保持未动以避免冲突；合并时以 Fix-A 版本为准，并用 `CONTRAST.md` 复验。
5. **语义色文本**：accent/success 等语义色在浅色 surface 上 3.6–4.4:1，用于控件/图标（非文本 ≥3:1）与按钮；正文统一使用 `textPrimary/textSecondary`（≥4.5:1）。真机可用辅助功能对比度检查复核状态胶囊小字。
6. **引导弹层时序**：欢迎页收起后延迟 0.35s 再弹连接/配对 sheet，真机走查确认；极端慢设备若未弹出可按回退入口（对话/DSH Tab）完成。
7. **DSH 配对页数**：代码路径为欢迎页→添加实例→控制台（2–3 页），扫码器为内嵌 sheet；真机走查确认无额外页面。
